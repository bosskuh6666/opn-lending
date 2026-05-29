// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Script.sol";
import "../contracts/InterestRateModel.sol";
import "../contracts/PriceOracle.sol";
import "../contracts/LendingPool.sol";
import "../contracts/MockERC20.sol";

contract DeployScript is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        vm.startBroadcast(deployerPrivateKey);

        // Deploy Interest Rate Model
        // baseRate: 2%, multiplier: 10%, jumpMultiplier: 100%, optimal: 80%
        InterestRateModel interestRateModel = new InterestRateModel(
            0.02e18,  // 2% base rate
            0.1e18,   // 10% slope below kink
            1e18,     // 100% slope above kink
            0.8e18    // 80% optimal utilization
        );

        // Deploy Price Oracle
        PriceOracle priceOracle = new PriceOracle();

        // Deploy Lending Pool
        LendingPool lendingPool = new LendingPool(
            address(interestRateModel),
            address(priceOracle)
        );

        // Deploy mock tokens for testing
        MockERC20 mockUSDC = new MockERC20("USD Coin", "USDC", 6);
        MockERC20 mockWETH = new MockERC20("Wrapped ETH", "WETH", 18);
        MockERC20 mockOPN = new MockERC20("Wrapped OPN", "wOPN", 18);

        // Set prices (USD, scaled 1e18)
        priceOracle.setPrice(address(mockUSDC), 1e18);       // $1
        priceOracle.setPrice(address(mockWETH), 2500e18);    // $2500
        priceOracle.setPrice(address(mockOPN), 0.5e18);      // $0.50

        // Create markets
        // USDC: 80% LTV, 10% reserve, 5% liquidation bonus
        lendingPool.createMarket(
            address(mockUSDC),
            "OPN Lending USDC",
            "oUSDC",
            8000,  // 80% collateral factor
            1000,  // 10% reserve factor
            500    // 5% liquidation bonus
        );

        // WETH: 75% LTV, 10% reserve, 8% liquidation bonus
        lendingPool.createMarket(
            address(mockWETH),
            "OPN Lending WETH",
            "oWETH",
            7500,
            1000,
            800
        );

        // wOPN: 60% LTV, 15% reserve, 10% liquidation bonus
        lendingPool.createMarket(
            address(mockOPN),
            "OPN Lending wOPN",
            "owOPN",
            6000,
            1500,
            1000
        );

        vm.stopBroadcast();

        // Log deployed addresses
        console.log("=== OPN Lending Deployed ===");
        console.log("InterestRateModel:", address(interestRateModel));
        console.log("PriceOracle:", address(priceOracle));
        console.log("LendingPool:", address(lendingPool));
        console.log("Mock USDC:", address(mockUSDC));
        console.log("Mock WETH:", address(mockWETH));
        console.log("Mock wOPN:", address(mockOPN));
    }
}
