# OPN Lending Protocol

A decentralized lending and borrowing protocol built on OPN Chain. Supply assets to earn interest, borrow against your collateral, and participate in liquidations.

## Features

- **Multi-asset lending/borrowing** — Supply and borrow USDC, WETH, and wOPN
- **Variable interest rates** — Kinked rate model (similar to Compound/Aave) that adjusts based on utilization
- **Health factor monitoring** — Real-time position health tracking
- **Liquidation mechanism** — Incentivized liquidations to maintain protocol solvency
- **Receipt tokens (oTokens)** — ERC-20 tokens representing your deposits

## Architecture

```
┌─────────────────────────────────────────────────┐
│                  LendingPool                      │
│  ┌───────────┐  ┌──────────┐  ┌──────────────┐ │
│  │  Deposit  │  │  Borrow  │  │  Liquidate   │ │
│  └───────────┘  └──────────┘  └──────────────┘ │
├─────────────────────────────────────────────────┤
│  InterestRateModel  │  PriceOracle  │  OToken   │
└─────────────────────────────────────────────────┘
```

### Contracts

| Contract | Address | Description |
|----------|---------|-------------|
| LendingPool | `0xeCA4635b6f53d18944B247828770c33f28720bFE` | Core protocol logic |
| PriceOracle | `0x9A1AfE3e2E5d30Da468ECA438C67970997864e22` | Asset price feeds |
| InterestRateModel | `0x5C417bBEb6dD26F5DF2B236D408F47dFb5dE9897` | Rate calculation |
| Mock USDC | `0x61c1380aD54097Dbd36ECD94074454A6b9EaaEFE` | Test stablecoin |
| Mock WETH | `0x648859da0De17e92796F962b532A331929147f57` | Test wrapped ETH |
| Mock wOPN | `0x49c7d14Cedf64f30e301fcb154d1C5F46B4223DA` | Test wrapped OPN |

All contracts deployed on **OPN Chain Testnet** (Chain ID: 984).

## Markets

| Asset | Collateral Factor | Reserve Factor | Liquidation Bonus |
|-------|:-:|:-:|:-:|
| USDC | 80% | 10% | 5% |
| WETH | 75% | 10% | 8% |
| wOPN | 60% | 15% | 10% |

## Interest Rate Model

Kinked model with parameters:
- Base rate: 2% APY
- Slope (below optimal): 10%
- Jump slope (above optimal): 100%
- Optimal utilization: 80%

## Tech Stack

- **Smart Contracts**: Solidity 0.8.20, OpenZeppelin
- **Framework**: Foundry (forge, cast)
- **Frontend**: Vanilla HTML/JS + ethers.js v6
- **Chain**: OPN Chain Testnet (EVM-compatible, Cosmos SDK + Tendermint BFT)

## Development

### Prerequisites
- [Foundry](https://getfoundry.sh/)

### Build
```bash
forge build
```

### Test
```bash
forge test
```

### Deploy
```bash
PRIVATE_KEY=0x... forge script script/Deploy.s.sol:DeployScript \
  --rpc-url https://testnet-rpc.iopn.tech \
  --broadcast --legacy
```

## Roadmap

- [ ] Multi-decimal token support (6/8/18 decimals normalization)
- [ ] Flash loans
- [ ] Governance token & DAO
- [ ] Chainlink oracle integration (when available on OPN)
- [ ] Liquidation bot
- [ ] Advanced frontend with charts and analytics

## License

MIT
