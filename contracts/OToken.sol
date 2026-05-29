// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/**
 * @title OToken
 * @notice Receipt token representing deposits in OPN Lending
 * @dev Minted on deposit, burned on withdrawal. Only LendingPool can mint/burn.
 */
contract OToken is ERC20 {
    address public immutable lendingPool;
    address public immutable underlying;

    modifier onlyLendingPool() {
        require(msg.sender == lendingPool, "Only LendingPool");
        _;
    }

    constructor(
        string memory name,
        string memory symbol,
        address _underlying
    ) ERC20(name, symbol) {
        lendingPool = msg.sender;
        underlying = _underlying;
    }

    function mint(address to, uint256 amount) external onlyLendingPool {
        _mint(to, amount);
    }

    function burn(address from, uint256 amount) external onlyLendingPool {
        _burn(from, amount);
    }
}
