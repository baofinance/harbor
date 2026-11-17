// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {ERC20PermitUpgradeable} from "@openzeppelin/contracts-upgradeable/token/ERC20/extensions/ERC20PermitUpgradeable.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {IERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Permit.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

import {HarborOwnable} from "@bao/HarborOwnable.sol";
import {Token} from "@bao/Token.sol";
import {IMintable} from "@bao/interfaces/IMintable.sol";
import {IBurnableFrom} from "@bao/interfaces/IBurnableFrom.sol";

import {IPeggedToken_v1} from "@harbor/interfaces/IPeggedToken_v1.sol";
import {IPeggedTokenMarket_v1} from "@harbor/interfaces/IPeggedTokenMarket_v1.sol";
import {IMinter_v3} from "@harbor/interfaces/IMinter_v3.sol";

/// @title Harbor pegged token
/// @notice The pegged token of an underlying, shared by its markets. It keeps the list of its markets and each
///         market's count, and holders redeem through it. See `IPeggedToken_v1`.
/// @dev Runs behind the proxies `MintableBurnableERC20_v1` was deployed behind. The ERC-20, permit and initialized
///      state are in OpenZeppelin's namespaces, as there, and `HarborOwnable` keeps the owner in the slots
///      `BaoOwnableRoles` used. Version 1's role bits stay in their seeded slots, and nothing reads them. Version 1 is
///      bao-base's, outside this repo's validated build, so `test/upgrade/PeggedTokenUpgrade.t.sol` proves the upgrade
///      from it on a proxy of it.
// solhint-disable-next-line contract-name-capwords
contract PeggedToken_v1 is
    Initializable,
    UUPSUpgradeable,
    ERC20PermitUpgradeable,
    HarborOwnable,
    ReentrancyGuardTransient,
    IPeggedToken_v1,
    IMintable,
    IBurnableFrom
{
    /// @notice A market of this token.
    /// @dev One slot: the count is checked into 240 bits whenever it grows.
    struct Market {
        // the pegged tokens the market has minted, less those burned through it
        uint240 minted;
        // on the list, for good
        bool listed;
        // allowed to mint
        bool mints;
    }

    /// @custom:storage-location erc7201:bao.storage.PeggedToken
    struct PeggedTokenStorage {
        // the markets, in the order they were added; it only grows
        address[] markets;
        mapping(address market => Market) marketByAddress;
    }

    /// @dev keccak256(abi.encode(uint256(keccak256("bao.storage.PeggedToken")) - 1)) & ~bytes32(uint256(0xff))
    bytes32 private constant _PEGGED_TOKEN_STORAGE = 0x5f71d2db4698728da7d9be9f5e52b2950d4fef9612f3b91ece3f528a17209800;

    /// @notice In UUPS proxies the constructor is used only to stop the implementation being initialized.
    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    /// @notice Initialize a new token's proxy.
    /// @param deployerOwner_ The initial owner, used by the deploy script to configure the contract.
    /// @param pendingOwner_ The address the deployer hands ownership to.
    /// @param name_ The ERC-20 name.
    /// @param symbol_ The ERC-20 symbol.
    function initialize(
        address deployerOwner_,
        address pendingOwner_,
        string memory name_,
        string memory symbol_
    ) external initializer {
        _initializeOwner(deployerOwner_, pendingOwner_);
        __ERC20_init(name_, symbol_);
        __ERC20Permit_init(name_);
    }

    /// @inheritdoc IPeggedToken_v1
    /// @dev Runs in the upgrade from `MintableBurnableERC20_v1`, while each Minter still reports `peggedTokenBalance()`.
    function initializeMarkets(address[] calldata minters) external reinitializer(2) onlyOwner {
        PeggedTokenStorage storage $ = _getPeggedTokenStorage();
        if ($.markets.length != 0) {
            revert MarketsAlreadyListed();
        }
        uint256 sum;
        for (uint256 i = 0; i < minters.length; i++) {
            address minter = minters[i];
            _addMarket($, minter);
            // slither-disable-next-line calls-loop each market's count is read from its own minter
            uint256 count = IMinter_v3(minter).peggedTokenBalance();
            $.marketByAddress[minter].minted = SafeCast.toUint240(count);
            sum += count;
        }
        uint256 supply = totalSupply();
        if (sum != supply) {
            revert MintedCountsDoNotSumToSupply(sum, supply);
        }
    }

    /// @notice Only the owner may upgrade this contract.
    function _authorizeUpgrade(address) internal override onlyOwner {} // solhint-disable-line no-empty-blocks

    /// @notice Returns true if a given interface is supported.
    function supportsInterface(bytes4 interfaceId) public view virtual override returns (bool) {
        return
            interfaceId == type(IPeggedToken_v1).interfaceId ||
            interfaceId == type(IERC20).interfaceId ||
            interfaceId == type(IERC20Metadata).interfaceId ||
            interfaceId == type(IERC20Permit).interfaceId ||
            interfaceId == type(IMintable).interfaceId ||
            interfaceId == type(IBurnableFrom).interfaceId ||
            super.supportsInterface(interfaceId);
    }

    /*//////////////////////////////////////////////////////////////
                            THE MARKETS
    //////////////////////////////////////////////////////////////*/

    /// @inheritdoc IPeggedToken_v1
    function addMarket(address market) external onlyOwner {
        _addMarket(_getPeggedTokenStorage(), market);
    }

    /// @inheritdoc IPeggedToken_v1
    function setMarketMinting(address market, bool mints) external onlyOwner {
        Market storage market_ = _getPeggedTokenStorage().marketByAddress[market];
        if (!market_.listed) {
            revert MarketNotListed(market);
        }
        _setMarketMinting(market, market_, mints);
    }

    /// @inheritdoc IMintable
    /// @dev Only a listed market that may mint, and the amount is added to its count.
    function mint(address to, uint256 amount) external {
        address market = _msgSender();
        Market storage market_ = _getPeggedTokenStorage().marketByAddress[market];
        if (!market_.mints) {
            revert MarketNotMinting(market);
        }
        market_.minted = SafeCast.toUint240(market_.minted + amount);
        _mint(to, amount);
    }

    /// @inheritdoc IBurnableFrom
    /// @dev Only a listed market, within its count and within `from`'s allowance to it; the amount is subtracted from
    ///      its count.
    function burnFrom(address from, uint256 amount) external {
        address market = _msgSender();
        Market storage market_ = _getPeggedTokenStorage().marketByAddress[market];
        if (!market_.listed) {
            revert MarketNotListed(market);
        }
        uint256 minted = market_.minted;
        if (amount > minted) {
            revert BurnExceedsMinted(market, minted, amount);
        }
        // fits: it is less than a value that fitted
        market_.minted = uint240(minted - amount);
        _spendAllowance(from, market, amount);
        _burn(from, amount);
    }

    /// @inheritdoc IPeggedToken_v1
    function markets() external view returns (address[] memory markets_) {
        markets_ = _getPeggedTokenStorage().markets;
    }

    /// @inheritdoc IPeggedToken_v1
    function mintedBy(address market) external view returns (uint256 minted) {
        minted = _getPeggedTokenStorage().marketByAddress[market].minted;
    }

    /// @inheritdoc IPeggedToken_v1
    function marketOf(address market) external view returns (bool listed, bool mints, uint256 minted) {
        Market storage market_ = _getPeggedTokenStorage().marketByAddress[market];
        (listed, mints, minted) = (market_.listed, market_.mints, market_.minted);
    }

    /// @dev Lists `market` for good and allows its minting: the one path a market joins the list by, from
    ///      `addMarket` and from `initializeMarkets`.
    function _addMarket(PeggedTokenStorage storage $, address market) private {
        Token.ensureNonZeroAddress(market);
        Market storage market_ = $.marketByAddress[market];
        if (market_.listed) {
            revert MarketAlreadyListed(market);
        }
        market_.listed = true;
        $.markets.push(market);
        emit MarketAdded(market);
        _setMarketMinting(market, market_, true);
    }

    /// @dev The one path a market's permission to mint is set by.
    function _setMarketMinting(address market, Market storage market_, bool mints) private {
        market_.mints = mints;
        emit MarketMintingSet(market, mints);
    }

    function _getPeggedTokenStorage() private pure returns (PeggedTokenStorage storage $) {
        // solhint-disable-next-line no-inline-assembly
        assembly ("memory-safe") {
            $.slot := _PEGGED_TOKEN_STORAGE
        }
    }

    /*//////////////////////////////////////////////////////////////
                            REDEMPTION
    //////////////////////////////////////////////////////////////*/

    /// @inheritdoc IPeggedToken_v1
    /// @dev Takes the amount, approves each market for exactly its part, and has each burn it with `burnFrom` and pay
    ///      the receiver. Nothing is caught, so a market's revert reverts the whole redemption.
    function redeemForCollateral(
        uint256 amount,
        address receiver,
        uint256[] calldata minWrappedCollateralOut
    ) external nonReentrant returns (uint256[] memory wrappedCollateralOut) {
        PeggedTokenStorage storage $ = _getPeggedTokenStorage();
        amount = Token.allOf(_msgSender(), address(this), amount);
        if (minWrappedCollateralOut.length != $.markets.length) {
            revert MinimumsDoNotMatchMarkets(minWrappedCollateralOut.length, $.markets.length);
        }
        // the parts come from the counts and the supply as they stand, before any market burns
        uint256[] memory parts = _parts($, amount);
        uint256 balanceBefore = balanceOf(address(this));
        _transfer(_msgSender(), address(this), amount);

        wrappedCollateralOut = new uint256[](parts.length);
        bool paid;
        for (uint256 i = 0; i < parts.length; i++) {
            address market = $.markets[i];
            // slither-disable-next-line incorrect-equality
            if (parts[i] == 0) {
                if (minWrappedCollateralOut[i] != 0) {
                    revert MarketPaysLessThanMinimum(market, 0, minWrappedCollateralOut[i]);
                }
            } else {
                _approve(address(this), market, parts[i]);
                // wake-disable-next-line reentrancy // the markets are the owner's, and this call is nonReentrant
                // slither-disable-next-line calls-loop each market redeems its own part
                wrappedCollateralOut[i] = IPeggedTokenMarket_v1(market).redeemPeggedToken(
                    parts[i],
                    receiver,
                    minWrappedCollateralOut[i]
                );
                paid = paid || wrappedCollateralOut[i] != 0;
            }
        }

        if (balanceOf(address(this)) != balanceBefore) {
            revert PartNotBurned(balanceBefore, balanceOf(address(this)));
        }
        if (!paid) {
            revert RedemptionPaysNothing(amount);
        }
        emit RedeemedForCollateral(_msgSender(), receiver, amount, parts, wrappedCollateralOut);
    }

    /// @inheritdoc IPeggedToken_v1
    function previewRedeemForCollateral(uint256 amount) external view returns (uint256[] memory wrappedCollateralOut) {
        PeggedTokenStorage storage $ = _getPeggedTokenStorage();
        uint256[] memory parts = _parts($, amount);
        wrappedCollateralOut = new uint256[](parts.length);
        for (uint256 i = 0; i < parts.length; i++) {
            if (parts[i] != 0) {
                // slither-disable-next-line unused-return,calls-loop only what each market would pay is previewed
                (, , , , wrappedCollateralOut[i], , ) = IPeggedTokenMarket_v1($.markets[i]).redeemPeggedTokenDryRun(
                    parts[i]
                );
            }
        }
    }

    /// @inheritdoc IPeggedToken_v1
    /// @dev Reads only the markets with a count, so a market with nothing minted, paused or not, is never called.
    function fairValue() external view returns (uint256 fairValue_) {
        // the zero address is never listed, so every market is asked
        fairValue_ = _fairValue(_getPeggedTokenStorage(), address(0), 0);
    }

    /// @inheritdoc IPeggedToken_v1
    /// @dev Reads only the other markets with a count. The caller's price is its own: a listed market that gave a
    ///      wrong one could as well report it from its `peggedTokenPrice()`.
    function fairValueWithCallerPrice(uint256 callerPrice) external view returns (uint256 fairValue_) {
        PeggedTokenStorage storage $ = _getPeggedTokenStorage();
        address caller = _msgSender();
        if (!$.marketByAddress[caller].listed) {
            revert MarketNotListed(caller);
        }
        fairValue_ = _fairValue($, caller, callerPrice);
    }

    /// @dev The markets' pegged token prices weighted by their counts, `caller`'s taken as `callerPrice` and every
    ///      other market's asked of it; 1e18 with nothing minted.
    function _fairValue(
        PeggedTokenStorage storage $,
        address caller,
        uint256 callerPrice
    ) private view returns (uint256 fairValue_) {
        uint256 supply = totalSupply();
        // slither-disable-next-line incorrect-equality
        if (supply == 0) {
            fairValue_ = 1 ether;
        } else {
            uint256 valueE18;
            for (uint256 i = 0; i < $.markets.length; i++) {
                address market = $.markets[i];
                uint256 minted = $.marketByAddress[market].minted;
                if (minted != 0) {
                    // slither-disable-next-line calls-loop each market's price is its own
                    uint256 price = market == caller ? callerPrice : IPeggedTokenMarket_v1(market).peggedTokenPrice();
                    valueE18 += price * minted;
                }
            }
            // the counts sum to the supply, so this is the count-weighted average of the prices
            fairValue_ = valueE18 / supply;
        }
    }

    /// @dev Each market's part of `amount`, by count, rounded so that the parts sum to `amount`: market i's part is
    ///      floor(amount × the first i counts / supply) less the same for the first i - 1. So each part is within a
    ///      wei of its exact share, and none exceeds its market's count while `amount` is at most the supply.
    function _parts(PeggedTokenStorage storage $, uint256 amount) private view returns (uint256[] memory parts) {
        uint256 listed = $.markets.length;
        parts = new uint256[](listed);
        uint256 supply = totalSupply();
        // slither-disable-next-line incorrect-equality
        if (supply != 0) {
            uint256 counted;
            uint256 shareBefore;
            for (uint256 i = 0; i < listed; i++) {
                counted += $.marketByAddress[$.markets[i]].minted;
                uint256 share = Math.mulDiv(amount, counted, supply);
                parts[i] = share - shareBefore;
                shareBefore = share;
            }
        }
    }
}
