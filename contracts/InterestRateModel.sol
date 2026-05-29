// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title Interest Rate Model
 * @notice Kinked interest rate model (similar to Compound/Aave)
 * @dev Rates increase slowly below optimal utilization, then steeply above
 */
contract InterestRateModel {
    uint256 public constant BASIS_POINTS = 10000;

    // Rate parameters (per year, scaled by 1e18)
    uint256 public baseRate;          // Base borrow rate (e.g. 2% = 0.02e18)
    uint256 public multiplier;        // Rate slope below kink
    uint256 public jumpMultiplier;    // Rate slope above kink
    uint256 public optimalUtilization; // Kink point (e.g. 80% = 0.8e18)

    constructor(
        uint256 _baseRate,
        uint256 _multiplier,
        uint256 _jumpMultiplier,
        uint256 _optimalUtilization
    ) {
        baseRate = _baseRate;
        multiplier = _multiplier;
        jumpMultiplier = _jumpMultiplier;
        optimalUtilization = _optimalUtilization;
    }

    /**
     * @notice Calculate borrow rate based on utilization
     * @param utilization Current utilization rate (scaled by 1e18)
     * @return Borrow rate per year (scaled by 1e18)
     */
    function getBorrowRate(uint256 utilization) external view returns (uint256) {
        if (utilization <= optimalUtilization) {
            return baseRate + (utilization * multiplier / 1e18);
        } else {
            uint256 normalRate = baseRate + (optimalUtilization * multiplier / 1e18);
            uint256 excessUtilization = utilization - optimalUtilization;
            return normalRate + (excessUtilization * jumpMultiplier / 1e18);
        }
    }

    /**
     * @notice Calculate supply rate
     * @param utilization Current utilization rate (scaled by 1e18)
     * @param reserveFactor Protocol reserve factor (basis points)
     * @return Supply rate per year (scaled by 1e18)
     */
    function getSupplyRate(uint256 utilization, uint256 reserveFactor) external view returns (uint256) {
        uint256 borrowRate = this.getBorrowRate(utilization);
        uint256 rateToSuppliers = borrowRate * (BASIS_POINTS - reserveFactor) / BASIS_POINTS;
        return utilization * rateToSuppliers / 1e18;
    }
}
