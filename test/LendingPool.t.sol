// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../contracts/InterestRateModel.sol";
import "../contracts/PriceOracle.sol";
import "../contracts/LendingPool.sol";
import "../contracts/MockERC20.sol";

contract LendingPoolTest is Test {
    LendingPool public pool;
    InterestRateModel public irm;
    PriceOracle public oracle;
    MockERC20 public usdc;
    MockERC20 public weth;

    address public alice = makeAddr("alice");
    address public bob = makeAddr("bob");

    function setUp() public {
        irm = new InterestRateModel(0.02e18, 0.1e18, 1e18, 0.8e18);
        oracle = new PriceOracle();
        pool = new LendingPool(address(irm), address(oracle));

        // Use 18 decimals for all tokens (simplifies health factor math)
        usdc = new MockERC20("USDC", "USDC", 18);
        weth = new MockERC20("WETH", "WETH", 18);

        oracle.setPrice(address(usdc), 1e18);        // $1
        oracle.setPrice(address(weth), 2500e18);     // $2500

        pool.createMarket(address(usdc), "oUSDC", "oUSDC", 8000, 1000, 500);
        pool.createMarket(address(weth), "oWETH", "oWETH", 7500, 1000, 800);

        // Fund users
        usdc.mint(alice, 100_000e18);
        usdc.mint(bob, 100_000e18);
        weth.mint(alice, 100e18);
        weth.mint(bob, 100e18);
    }

    function test_Deposit() public {
        vm.startPrank(alice);
        usdc.approve(address(pool), 10_000e18);
        pool.deposit(address(usdc), 10_000e18);
        vm.stopPrank();

        (uint256 deposited,,) = pool.userAccounts(address(usdc), alice);
        assertEq(deposited, 10_000e18);
    }

    function test_Withdraw() public {
        vm.startPrank(alice);
        usdc.approve(address(pool), 10_000e18);
        pool.deposit(address(usdc), 10_000e18);
        pool.withdraw(address(usdc), 5_000e18);
        vm.stopPrank();

        (uint256 deposited,,) = pool.userAccounts(address(usdc), alice);
        assertEq(deposited, 5_000e18);
    }

    function test_BorrowAndRepay() public {
        // Alice deposits WETH as collateral
        vm.startPrank(alice);
        weth.approve(address(pool), 10e18);
        pool.deposit(address(weth), 10e18);
        vm.stopPrank();

        // Bob deposits USDC (liquidity)
        vm.startPrank(bob);
        usdc.approve(address(pool), 50_000e18);
        pool.deposit(address(usdc), 50_000e18);
        vm.stopPrank();

        // Alice borrows USDC against WETH collateral
        // 10 WETH * $2500 * 75% LTV = $18,750 max borrow
        vm.startPrank(alice);
        pool.borrow(address(usdc), 10_000e18);
        vm.stopPrank();

        (,uint256 borrowed,) = pool.userAccounts(address(usdc), alice);
        assertEq(borrowed, 10_000e18);

        // Repay
        vm.startPrank(alice);
        usdc.approve(address(pool), 10_000e18);
        pool.repay(address(usdc), 10_000e18);
        vm.stopPrank();

        (,uint256 borrowedAfter,) = pool.userAccounts(address(usdc), alice);
        assertEq(borrowedAfter, 0);
    }

    function test_CannotBorrowOverCollateral() public {
        vm.startPrank(alice);
        weth.approve(address(pool), 1e18);
        pool.deposit(address(weth), 1e18);
        vm.stopPrank();

        // Bob provides liquidity
        vm.startPrank(bob);
        usdc.approve(address(pool), 50_000e18);
        pool.deposit(address(usdc), 50_000e18);
        vm.stopPrank();

        // 1 WETH * $2500 * 75% = $1875 max
        vm.startPrank(alice);
        vm.expectRevert("Insufficient collateral");
        pool.borrow(address(usdc), 2_000e18); // Try to borrow $2000 > $1875
        vm.stopPrank();
    }

    function test_Liquidation() public {
        // Alice deposits WETH, borrows USDC near max
        vm.startPrank(alice);
        weth.approve(address(pool), 1e18);
        pool.deposit(address(weth), 1e18);
        vm.stopPrank();

        vm.startPrank(bob);
        usdc.approve(address(pool), 50_000e18);
        pool.deposit(address(usdc), 50_000e18);
        vm.stopPrank();

        // 1 WETH * $2500 * 75% = $1875 max. Borrow $1800 (close to max)
        vm.startPrank(alice);
        pool.borrow(address(usdc), 1_800e18);
        vm.stopPrank();

        // Price drops: WETH $2500 -> $2000
        // New max: 1 WETH * $2000 * 75% = $1500 < $1800 debt => unhealthy
        oracle.setPrice(address(weth), 2000e18);

        // Bob liquidates Alice (repay 50% = 900 USDC)
        vm.startPrank(bob);
        usdc.approve(address(pool), 900e18);
        pool.liquidate(alice, address(usdc), address(weth), 900e18);
        vm.stopPrank();

        // Alice's debt should be reduced
        (,uint256 borrowed,) = pool.userAccounts(address(usdc), alice);
        assertEq(borrowed, 900e18); // 1800 - 900
    }

    function test_InterestAccrual() public {
        vm.startPrank(alice);
        weth.approve(address(pool), 10e18);
        pool.deposit(address(weth), 10e18);
        vm.stopPrank();

        vm.startPrank(bob);
        usdc.approve(address(pool), 50_000e18);
        pool.deposit(address(usdc), 50_000e18);
        vm.stopPrank();

        vm.startPrank(alice);
        pool.borrow(address(usdc), 10_000e18);
        vm.stopPrank();

        // Fast forward 1 year
        vm.warp(block.timestamp + 365 days);

        // Trigger interest accrual by doing a small deposit
        vm.startPrank(bob);
        usdc.approve(address(pool), 1e18);
        pool.deposit(address(usdc), 1e18);
        vm.stopPrank();

        // Borrow balance should have increased due to interest
        uint256 borrowBalance = pool.getBorrowBalance(address(usdc), alice);
        assertGt(borrowBalance, 10_000e18);
    }

    function test_HealthFactor() public {
        vm.startPrank(alice);
        weth.approve(address(pool), 10e18);
        pool.deposit(address(weth), 10e18);
        vm.stopPrank();

        // No borrows = max health
        uint256 hf = pool.getHealthFactor(alice);
        assertEq(hf, type(uint256).max);

        vm.startPrank(bob);
        usdc.approve(address(pool), 50_000e18);
        pool.deposit(address(usdc), 50_000e18);
        vm.stopPrank();

        vm.startPrank(alice);
        pool.borrow(address(usdc), 10_000e18);
        vm.stopPrank();

        hf = pool.getHealthFactor(alice);
        assertGt(hf, 1e18); // Should be healthy
    }
}
