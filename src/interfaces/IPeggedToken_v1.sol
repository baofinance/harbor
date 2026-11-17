// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {IToken} from "@bao/interfaces/IToken.sol";

/// @title The pegged token of an underlying, shared by its markets
/// @notice Keeps the list of the markets that mint the pegged token, and each market's count: the pegged tokens it has
///         minted, less those burned through it. Holders redeem through this token, never at a market. A redemption is
///         split over the markets by their counts, and each market pays its part at its own price, so every holder is
///         paid the same fair value whatever the order in which holders redeem.
/// @dev Extends `IToken` for the errors of the `Token` library it uses: `ZeroInputBalance` and `ZeroAddress`.
// solhint-disable-next-line contract-name-capwords
interface IPeggedToken_v1 is IToken {
    /*//////////////////////////////////////////////////////////////
                                EVENTS
    //////////////////////////////////////////////////////////////*/

    /// @notice `market` is on the list of markets, for good.
    event MarketAdded(address indexed market);

    /// @notice `market` may mint, or may not.
    event MarketMintingSet(address indexed market, bool mints);

    /// @notice `caller` redeemed `amount` pegged tokens: `parts[i]` at the i-th market, which paid
    ///         `wrappedCollateralOut[i]` of its wrapped collateral to `receiver`.
    event RedeemedForCollateral(
        address indexed caller,
        address indexed receiver,
        uint256 amount,
        uint256[] parts,
        uint256[] wrappedCollateralOut
    );

    /*//////////////////////////////////////////////////////////////
                                ERRORS
    //////////////////////////////////////////////////////////////*/

    /// @notice `market` is on the list already.
    error MarketAlreadyListed(address market);

    /// @notice `market` is not on the list.
    error MarketNotListed(address market);

    /// @notice `market` is not on the list, or may not mint.
    error MarketNotMinting(address market);

    /// @notice `market` was asked to burn `amount`, more than its count, `minted`.
    error BurnExceedsMinted(address market, uint256 minted, uint256 amount);

    /// @notice `given` minimums were passed for `listed` markets.
    error MinimumsDoNotMatchMarkets(uint256 given, uint256 listed);

    /// @notice `market` pays `paid`, less than its `minimum`.
    error MarketPaysLessThanMinimum(address market, uint256 paid, uint256 minimum);

    /// @notice This token held `balanceBefore` before a redemption and `balanceAfter` once its markets had redeemed.
    error PartNotBurned(uint256 balanceBefore, uint256 balanceAfter);

    /// @notice No market paid anything for a redemption of `amount`.
    error RedemptionPaysNothing(uint256 amount);

    /// @notice The markets of a token that has markets already were asked to be listed.
    error MarketsAlreadyListed();

    /// @notice The markets' counts sum to `sum`, and the supply is `supply`.
    error MintedCountsDoNotSumToSupply(uint256 sum, uint256 supply);

    /*//////////////////////////////////////////////////////////////
                            THE MARKETS
    //////////////////////////////////////////////////////////////*/

    /// @notice Add `market` to the list, for good, and allow its minting. Owner only.
    /// @dev Makes no call to `market`, so it works on a predicted address before the market is deployed.
    function addMarket(address market) external;

    /// @notice Allow or stop `market`'s minting. Owner only. A market whose minting is stopped stays on the list,
    ///         and goes on burning, so it goes on redeeming its part.
    function setMarketMinting(address market, bool mints) external;

    /// @notice List the markets of a deployed token, taking each market's count from its `peggedTokenBalance()`.
    ///         Owner only, once, and only on a token with no markets. Reverts unless the counts sum to the supply.
    function initializeMarkets(address[] calldata minters) external;

    /// @notice The markets, in the order they were added. The list only grows.
    function markets() external view returns (address[] memory markets_);

    /// @notice `market`'s count: the pegged tokens it has minted, less those burned through it.
    function mintedBy(address market) external view returns (uint256 minted);

    /// @notice Whether `market` is on the list, whether it may mint, and its count.
    function marketOf(address market) external view returns (bool listed, bool mints, uint256 minted);

    /*//////////////////////////////////////////////////////////////
                            REDEMPTION
    //////////////////////////////////////////////////////////////*/

    /// @notice Redeem `amount` of the caller's pegged tokens for a part of every market's wrapped collateral, paid to
    ///         `receiver`. `type(uint256).max` is the caller's balance.
    /// @param minWrappedCollateralOut One minimum per market, in the order of `markets()`.
    /// @return wrappedCollateralOut What each market paid, in the order of `markets()`.
    function redeemForCollateral(
        uint256 amount,
        address receiver,
        uint256[] calldata minWrappedCollateralOut
    ) external returns (uint256[] memory wrappedCollateralOut);

    /// @notice What each market would pay for its part of a redemption of `amount`, in the order of `markets()`.
    function previewRedeemForCollateral(uint256 amount) external view returns (uint256[] memory wrappedCollateralOut);

    /// @notice The fair value of one pegged token, in units of 1e18: the markets' pegged token prices, weighted by
    ///         their counts. 1e18 with nothing minted.
    function fairValue() external view returns (uint256 fairValue_);

    /// @notice The fair value as `fairValue()` gives it, with the calling market's own price taken as `callerPrice`
    ///         instead of asked of it: for a market that has just priced itself, so that it does not read its price
    ///         source twice. Reverts `MarketNotListed` for a caller not on the list.
    function fairValueWithCallerPrice(uint256 callerPrice) external view returns (uint256 fairValue_);
}
