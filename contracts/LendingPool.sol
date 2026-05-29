// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "./InterestRateModel.sol";
import "./PriceOracle.sol";
import "./OToken.sol";

/**
 * @title OPN Lending Pool
 * @notice Core lending/borrowing protocol for OPN Chain
 * @dev Supports multiple assets with variable interest rates
 */
contract LendingPool is Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    // --- Structs ---
    struct Market {
        OToken oToken;              // Receipt token for suppliers
        uint256 totalDeposits;      // Total supplied
        uint256 totalBorrows;       // Total borrowed
        uint256 reserveFactor;      // Protocol fee (basis points, e.g. 1000 = 10%)
        uint256 collateralFactor;   // LTV ratio (basis points, e.g. 7500 = 75%)
        uint256 liquidationBonus;   // Bonus for liquidators (basis points, e.g. 500 = 5%)
        uint256 lastUpdateTimestamp;
        uint256 borrowIndex;        // Accumulated borrow interest index
        bool isActive;
    }

    struct UserAccount {
        uint256 deposited;          // Amount supplied
        uint256 borrowed;           // Amount borrowed (principal)
        uint256 borrowIndex;        // User's borrow index at last interaction
    }

    // --- State ---
    mapping(address => Market) public markets;
    mapping(address => mapping(address => UserAccount)) public userAccounts; // asset => user => account
    address[] public marketList;

    InterestRateModel public interestRateModel;
    PriceOracle public priceOracle;

    uint256 public constant BASIS_POINTS = 10000;
    uint256 public constant SECONDS_PER_YEAR = 365 days;

    // --- Events ---
    event MarketCreated(address indexed asset, address oToken);
    event Deposit(address indexed user, address indexed asset, uint256 amount);
    event Withdraw(address indexed user, address indexed asset, uint256 amount);
    event Borrow(address indexed user, address indexed asset, uint256 amount);
    event Repay(address indexed user, address indexed asset, uint256 amount);
    event Liquidate(
        address indexed liquidator,
        address indexed borrower,
        address indexed debtAsset,
        address collateralAsset,
        uint256 debtRepaid,
        uint256 collateralSeized
    );

    // --- Constructor ---
    constructor(
        address _interestRateModel,
        address _priceOracle
    ) Ownable(msg.sender) {
        interestRateModel = InterestRateModel(_interestRateModel);
        priceOracle = PriceOracle(_priceOracle);
    }

    // --- Admin ---
    function createMarket(
        address asset,
        string memory name,
        string memory symbol,
        uint256 collateralFactor,
        uint256 reserveFactor,
        uint256 liquidationBonus
    ) external onlyOwner {
        require(!markets[asset].isActive, "Market exists");
        require(collateralFactor <= 9000, "CF too high"); // Max 90%
        require(reserveFactor <= 5000, "RF too high");    // Max 50%

        OToken oToken = new OToken(name, symbol, asset);

        markets[asset] = Market({
            oToken: oToken,
            totalDeposits: 0,
            totalBorrows: 0,
            reserveFactor: reserveFactor,
            collateralFactor: collateralFactor,
            liquidationBonus: liquidationBonus,
            lastUpdateTimestamp: block.timestamp,
            borrowIndex: 1e18,
            isActive: true
        });

        marketList.push(asset);
        emit MarketCreated(asset, address(oToken));
    }

    // --- Core Functions ---

    /**
     * @notice Supply assets to earn interest
     */
    function deposit(address asset, uint256 amount) external nonReentrant {
        Market storage market = markets[asset];
        require(market.isActive, "Market not active");
        require(amount > 0, "Amount must be > 0");

        _accrueInterest(asset);

        IERC20(asset).safeTransferFrom(msg.sender, address(this), amount);

        market.totalDeposits += amount;
        userAccounts[asset][msg.sender].deposited += amount;

        // Mint oTokens 1:1 (simplified — production would use exchange rate)
        market.oToken.mint(msg.sender, amount);

        emit Deposit(msg.sender, asset, amount);
    }

    /**
     * @notice Withdraw supplied assets
     */
    function withdraw(address asset, uint256 amount) external nonReentrant {
        Market storage market = markets[asset];
        UserAccount storage account = userAccounts[asset][msg.sender];
        require(market.isActive, "Market not active");
        require(amount > 0, "Amount must be > 0");
        require(account.deposited >= amount, "Insufficient balance");

        _accrueInterest(asset);

        account.deposited -= amount;
        market.totalDeposits -= amount;

        // Check health factor after withdrawal
        require(_isHealthy(msg.sender), "Would make position unhealthy");

        market.oToken.burn(msg.sender, amount);
        IERC20(asset).safeTransfer(msg.sender, amount);

        emit Withdraw(msg.sender, asset, amount);
    }

    /**
     * @notice Borrow assets against collateral
     */
    function borrow(address asset, uint256 amount) external nonReentrant {
        Market storage market = markets[asset];
        require(market.isActive, "Market not active");
        require(amount > 0, "Amount must be > 0");
        require(market.totalDeposits - market.totalBorrows >= amount, "Insufficient liquidity");

        _accrueInterest(asset);

        UserAccount storage account = userAccounts[asset][msg.sender];

        // Update user borrow with current index
        if (account.borrowed > 0) {
            account.borrowed = _borrowBalanceOf(asset, msg.sender);
        }
        account.borrowIndex = market.borrowIndex;
        account.borrowed += amount;
        market.totalBorrows += amount;

        // Check health factor
        require(_isHealthy(msg.sender), "Insufficient collateral");

        IERC20(asset).safeTransfer(msg.sender, amount);

        emit Borrow(msg.sender, asset, amount);
    }

    /**
     * @notice Repay borrowed assets
     */
    function repay(address asset, uint256 amount) external nonReentrant {
        Market storage market = markets[asset];
        require(market.isActive, "Market not active");

        _accrueInterest(asset);

        UserAccount storage account = userAccounts[asset][msg.sender];
        uint256 borrowBalance = _borrowBalanceOf(asset, msg.sender);
        
        uint256 repayAmount = amount > borrowBalance ? borrowBalance : amount;
        require(repayAmount > 0, "Nothing to repay");

        IERC20(asset).safeTransferFrom(msg.sender, address(this), repayAmount);

        account.borrowed = borrowBalance - repayAmount;
        account.borrowIndex = market.borrowIndex;
        market.totalBorrows -= repayAmount;

        emit Repay(msg.sender, asset, repayAmount);
    }

    /**
     * @notice Liquidate an unhealthy position
     */
    function liquidate(
        address borrower,
        address debtAsset,
        address collateralAsset,
        uint256 debtAmount
    ) external nonReentrant {
        require(!_isHealthy(borrower), "Position is healthy");

        _accrueInterest(debtAsset);
        _accrueInterest(collateralAsset);

        Market storage debtMarket = markets[debtAsset];
        Market storage collateralMarket = markets[collateralAsset];

        uint256 borrowBalance = _borrowBalanceOf(debtAsset, borrower);
        // Can liquidate up to 50% of the debt
        uint256 maxLiquidation = borrowBalance / 2;
        uint256 actualDebt = debtAmount > maxLiquidation ? maxLiquidation : debtAmount;

        // Calculate collateral to seize (with bonus)
        uint256 debtValue = actualDebt * priceOracle.getPrice(debtAsset) / 1e18;
        uint256 collateralPrice = priceOracle.getPrice(collateralAsset);
        uint256 collateralToSeize = debtValue * (BASIS_POINTS + collateralMarket.liquidationBonus) / BASIS_POINTS * 1e18 / collateralPrice;

        UserAccount storage borrowerDebt = userAccounts[debtAsset][borrower];
        UserAccount storage borrowerCollateral = userAccounts[collateralAsset][borrower];

        require(borrowerCollateral.deposited >= collateralToSeize, "Not enough collateral");

        // Transfer debt from liquidator
        IERC20(debtAsset).safeTransferFrom(msg.sender, address(this), actualDebt);

        // Update borrower's debt
        borrowerDebt.borrowed = borrowBalance - actualDebt;
        borrowerDebt.borrowIndex = debtMarket.borrowIndex;
        debtMarket.totalBorrows -= actualDebt;

        // Seize collateral
        borrowerCollateral.deposited -= collateralToSeize;
        collateralMarket.totalDeposits -= collateralToSeize;
        collateralMarket.oToken.burn(borrower, collateralToSeize);

        // Send collateral to liquidator
        IERC20(collateralAsset).safeTransfer(msg.sender, collateralToSeize);

        emit Liquidate(msg.sender, borrower, debtAsset, collateralAsset, actualDebt, collateralToSeize);
    }

    // --- View Functions ---

    function getHealthFactor(address user) external view returns (uint256) {
        return _healthFactor(user);
    }

    function getBorrowBalance(address asset, address user) external view returns (uint256) {
        return _borrowBalanceOf(asset, user);
    }

    function getMarketData(address asset) external view returns (
        uint256 totalDeposits,
        uint256 totalBorrows,
        uint256 utilizationRate,
        uint256 supplyRate,
        uint256 borrowRate
    ) {
        Market storage market = markets[asset];
        totalDeposits = market.totalDeposits;
        totalBorrows = market.totalBorrows;
        utilizationRate = totalDeposits > 0 ? totalBorrows * 1e18 / totalDeposits : 0;
        borrowRate = interestRateModel.getBorrowRate(utilizationRate);
        supplyRate = interestRateModel.getSupplyRate(utilizationRate, market.reserveFactor);
    }

    function getMarketCount() external view returns (uint256) {
        return marketList.length;
    }

    // --- Internal ---

    function _accrueInterest(address asset) internal {
        Market storage market = markets[asset];
        uint256 timeElapsed = block.timestamp - market.lastUpdateTimestamp;
        if (timeElapsed == 0) return;

        if (market.totalBorrows > 0) {
            uint256 utilization = market.totalBorrows * 1e18 / market.totalDeposits;
            uint256 borrowRate = interestRateModel.getBorrowRate(utilization);
            uint256 interestAccumulated = market.totalBorrows * borrowRate * timeElapsed / SECONDS_PER_YEAR / 1e18;

            market.totalBorrows += interestAccumulated;
            market.borrowIndex += market.borrowIndex * borrowRate * timeElapsed / SECONDS_PER_YEAR / 1e18;

            // Reserve fee
            uint256 reserveAmount = interestAccumulated * market.reserveFactor / BASIS_POINTS;
            market.totalDeposits += (interestAccumulated - reserveAmount);
        }

        market.lastUpdateTimestamp = block.timestamp;
    }

    function _borrowBalanceOf(address asset, address user) internal view returns (uint256) {
        UserAccount storage account = userAccounts[asset][user];
        if (account.borrowed == 0) return 0;

        Market storage market = markets[asset];
        return account.borrowed * market.borrowIndex / account.borrowIndex;
    }

    function _isHealthy(address user) internal view returns (bool) {
        return _healthFactor(user) >= 1e18;
    }

    function _healthFactor(address user) internal view returns (uint256) {
        uint256 totalCollateralValue = 0;
        uint256 totalBorrowValue = 0;

        for (uint256 i = 0; i < marketList.length; i++) {
            address asset = marketList[i];
            Market storage market = markets[asset];
            UserAccount storage account = userAccounts[asset][user];
            uint256 price = priceOracle.getPrice(asset);

            if (account.deposited > 0) {
                totalCollateralValue += account.deposited * price * market.collateralFactor / BASIS_POINTS / 1e18;
            }
            if (account.borrowed > 0) {
                totalBorrowValue += _borrowBalanceOf(asset, user) * price / 1e18;
            }
        }

        if (totalBorrowValue == 0) return type(uint256).max;
        return totalCollateralValue * 1e18 / totalBorrowValue;
    }
}
