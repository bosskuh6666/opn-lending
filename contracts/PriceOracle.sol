// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title Price Oracle
 * @notice Simple price oracle for OPN Lending
 * @dev Owner-managed prices. In production, integrate Chainlink or similar.
 */
contract PriceOracle is Ownable {
    // asset => price in USD (scaled by 1e18)
    mapping(address => uint256) public prices;

    event PriceUpdated(address indexed asset, uint256 price);

    constructor() Ownable(msg.sender) {}

    /**
     * @notice Set price for an asset
     * @param asset Token address
     * @param price Price in USD (1e18 = $1)
     */
    function setPrice(address asset, uint256 price) external onlyOwner {
        require(price > 0, "Price must be > 0");
        prices[asset] = price;
        emit PriceUpdated(asset, price);
    }

    /**
     * @notice Set prices for multiple assets
     */
    function setPrices(address[] calldata assets, uint256[] calldata _prices) external onlyOwner {
        require(assets.length == _prices.length, "Length mismatch");
        for (uint256 i = 0; i < assets.length; i++) {
            require(_prices[i] > 0, "Price must be > 0");
            prices[assets[i]] = _prices[i];
            emit PriceUpdated(assets[i], _prices[i]);
        }
    }

    /**
     * @notice Get price for an asset
     * @param asset Token address
     * @return Price in USD (scaled by 1e18)
     */
    function getPrice(address asset) external view returns (uint256) {
        uint256 price = prices[asset];
        require(price > 0, "Price not set");
        return price;
    }
}
