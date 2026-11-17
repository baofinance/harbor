# Redeem Fee Calculation

## Overview

A pegged token is redeemed through the pegged token itself, which splits the redemption over its markets
and previews what each would pay. A leveraged token is redeemed at its market's Minter. Each Minter has
`dryRun` functions that simulate its part of a redemption without executing it. Use the previews and the
dry runs to show fees before the user signs.

## Redeem Pegged Token

The holder calls the pegged token, never a Minter: a Minter's `redeemPeggedToken` accepts only the pegged
token as its caller. The token splits a redemption over its markets by each one's minted count, and each
market pays its part in its own wrapped collateral, at its own price and through its own fee schedule
(spec §5.3). Every holder redeems at the pegged token's fair value, whichever market minted their tokens.
No approval is needed: the token moves the holder's own tokens.

```solidity
// on the pegged token
function markets() external view returns (address[] memory markets_); // the order of every array below
function mintedBy(address market) external view returns (uint256 minted); // a market's count
function fairValue() external view returns (uint256 fairValue_); // what one token redeems at, 1e18
function previewRedeemForCollateral(uint256 amount)
    external view returns (uint256[] memory wrappedCollateralOut); // each market's payment
function redeemForCollateral(uint256 amount, address receiver, uint256[] calldata minWrappedCollateralOut)
    external returns (uint256[] memory wrappedCollateralOut);
```

`previewRedeemForCollateral(amount)` returns what each market would pay, its fee taken or its subsidy
added. The minimums are one per market, in the order of `markets()`; a market with no part takes a
minimum of 0.

A market's part is `amount × mintedBy(market) / totalSupply()`, rounded so the parts sum to `amount`:
every part but the last is rounded down, and the last takes what remains. To show a market's fee, call
that market's Minter dry run with its part:

```solidity
// on each Minter
function redeemPeggedTokenDryRun(uint256 peggedIn)
    external view returns (
        int256 incentiveRatio,             // Fee (positive) or subsidy (negative), 1e18 scale
        uint256 fee,                       // Fee amount in wrapped collateral
        uint256 subsidy,                   // Subsidy from the market's reserve pool, in wrapped collateral
        uint256 peggedRedeemed,            // Pegged tokens redeemed: burned even where nothing is paid
        uint256 wrappedCollateralReturned, // Collateral paid, the subsidy included
        uint256 price,                     // Price used
        uint256 rate                       // Conversion rate (underlying -> wrapped)
    );
```

## Redeem Leveraged Token

```solidity
function redeemLeveragedTokenDryRun(uint256 leveragedIn)
    external view returns (
        int256 incentiveRatio,
        uint256 fee,
        uint256 leveragedRedeemed,
        uint256 collateralReturned,
        uint256 price,
        uint256 rate
    );
```

The redemption itself is `redeemLeveragedToken` on the Minter, which needs the Minter approved for the
leveraged tokens.

## Understanding the Incentive Ratio

- **Positive**: Fee deducted from collateral. Example: `5000000000000000` (0.005e18) = **0.5% fee**
- **Negative**: Subsidy added. Example: `-3000000000000000` (-0.003e18) = **0.3% subsidy**
- **1e18**: Transaction is **blocked** (100% fee)

A subsidy is paid from the market's reserve pool. If the reserve pool is exhausted, the subsidy is
reduced to what it holds.

## Implementation

### Minimal ABI

```typescript
const PEGGED_TOKEN_ABI = [
  "function markets() view returns (address[])",
  "function mintedBy(address) view returns (uint256)",
  "function fairValue() view returns (uint256)",
  "function previewRedeemForCollateral(uint256) view returns (uint256[])",
  "function redeemForCollateral(uint256,address,uint256[]) returns (uint256[])",
];

const MINTER_ABI = [
  "function redeemPeggedTokenDryRun(uint256) view returns (int256, uint256, uint256, uint256, uint256, uint256, uint256)",
  "function redeemLeveragedTokenDryRun(uint256) view returns (int256, uint256, uint256, uint256, uint256, uint256)",
];
```

### Preview and Redeem a Pegged Token

```typescript
async function previewRedeemPegged(peggedTokenAddress: string, amount: bigint, provider: ethers.Provider) {
  const token = new Contract(peggedTokenAddress, PEGGED_TOKEN_ABI, provider);
  const [markets, previews, fairValue] = await Promise.all([
    token.markets(),
    token.previewRedeemForCollateral(amount),
    token.fairValue(),
  ]);
  return {
    fairValue, // 1e18 is one unit of the peg
    parts: markets.map((market: string, i: number) => ({ market, wrappedCollateralOut: previews[i] })),
  };
}

async function redeemPegged(peggedToken: Contract, amount: bigint, receiver: string) {
  const previews: bigint[] = await peggedToken.previewRedeemForCollateral(amount);
  const minimums = previews.map((wrappedOut) => (wrappedOut * 995n) / 1000n); // 0.5% on each market's part
  return peggedToken.redeemForCollateral(amount, receiver, minimums);
}
```

### A Market's Fee on Its Part

```typescript
async function marketRedeemFee(minterAddress: string, part: bigint, provider: ethers.Provider) {
  const minter = new Contract(minterAddress, MINTER_ABI, provider);
  const [incentiveRatio, fee, subsidy, , wrappedCollateralReturned] = await minter.redeemPeggedTokenDryRun(part);
  const ratio = BigInt(incentiveRatio.toString());
  return {
    fee,
    subsidy,
    wrappedCollateralReturned,
    feePercentage: ratio > 0n ? Number(ratio) / 1e16 : 0,
    subsidyPercentage: ratio < 0n ? Number(-ratio) / 1e16 : 0,
    isDisallowed: ratio === 10n ** 18n,
  };
}
```

### wagmi/viem Hook

```typescript
function useRedeemPeggedPreview(peggedTokenAddress: string, amount: string) {
  const amountWei = amount ? parseEther(amount) : 0n;

  const { data, isLoading, error } = useReadContract({
    address: peggedTokenAddress as `0x${string}`,
    abi: PEGGED_TOKEN_ABI,
    functionName: "previewRedeemForCollateral",
    args: [amountWei],
    query: { enabled: amountWei > 0n },
  });

  // data holds each market's payment, in the order of markets()
}
```

## Fee Structure Reference

Each market's schedules are on its Minter, `config()`, and change with its collateral ratio; read them
there rather than from a table here. Spec §7.3 shows the shape of one deployed class.

## Notes

- Fees are dynamic -- they change based on the current collateral ratio. Always call the preview and the
  dry-run right before showing transaction details.
- Even if the preview succeeds, the actual transaction may fail if a market's collateral ratio changes
  between the preview and execution: the minimums then refuse it.
- A market that cannot be priced stops the whole pegged token redemption, at every market.
- The `price` and `rate` values can be used to display the current exchange rate and price impact.
