# KipuBank V3 - Decentralized Banking System

KipuBank V3 is a decentralized banking protocol that allows users to deposit ETH and ERC20 tokens, which are automatically converted to USDC to maintain value stability. The system implements a traditional banking model with daily withdrawal limits and maximum deposit capacities.

### Deployed Contract

- **Network:** Sepolia Testnet
- **Address:** `0xbf8CFe32C527562Acf328430B8e72f6c7bb92Eb4`
- **Explorer:** [View on Etherscan](https://sepolia.etherscan.io/address/0xbf8CFe32C527562Acf328430B8e72f6c7bb92Eb4)

## 🚀 Implemented Improvements

### 1. Uniswap V2 Integration

**Why?** To maintain value stability and simplify fund management.

- **Automatic conversion:** All deposited assets are automatically converted to USDC
- **Slippage protection:** 1% slippage tolerance to protect against MEV
- **Gas optimization:** Single transaction for deposit + swap

### 2. Robust Access Control System

**Why?** Multi-level security and granular permission management.

- **OpenZeppelin AccessControl:** Defined roles (ADMIN_ROLE, MANAGER_ROLE)
- **Protected critical functions:** Only administrators can add tokens
- **Secure ownership transfer:** Two-step process

### 3. Advanced Security Protections

**Why?** Prevent common attacks and protect user funds.

- **ReentrancyGuard:** Protection against reentrancy attacks
- **SafeERC20:** Safe handling of tokens that don't follow strict ERC20 standard
- **Strict validations:** Balance, limits, and state checks

### 4. Intelligent Liquidity Management

**Why?** Optimize conversions and minimize slippage losses.

- **Pre-swap estimations:** Calculate expected output before execution
- **Optimized routes:** Use WETH as intermediate token when necessary
- **Dynamic limits:** Control total bank capacity

## 📋 Deployment Instructions

### Prerequisites

```bash
# Install Foundry
curl -L https://foundry.paradigm.xyz | bash
foundryup

# Clone repository
git clone https://github.com/Zelgadis-lol/KipuBankV3.git
cd KipuBankV3

# Install dependencies
forge install
```

### Environment Setup

1. **Create `.env` file:**

```bash
# Sepolia RPC URL
SEPOLIA_RPC_URL=https://ethereum-sepolia-rpc.publicnode.com

# Your private key (WITHOUT 0x prefix)
PRIVATE_KEY=your_private_key_here

# Etherscan API key for verification
ETHERSCAN_API_KEY=your_api_key_here
```

2. **Configure parameters in deployment script:**

```solidity
// script/KipuBank.s.sol
uint256 constant WITHDRAW_LIMIT = 10000 * 10**6; // 10,000 USDC
uint256 constant BANK_CAP = 1000000 * 10**6;     // 1,000,000 USDC
```

### Execute Deployment

**Option A: Deploy with automatic verification**

```bash
forge script script/KipuBank.s.sol --rpc-url sepolia --broadcast --verify
```

**Option B: Deploy and verify separately**

```bash
# 1. Deploy
forge script script/KipuBank.s.sol --rpc-url sepolia --broadcast

# 2. Verify (replace CONTRACT_ADDRESS)
forge verify-contract CONTRACT_ADDRESS src/KipuBank.sol:KipuBank --chain sepolia \
  --constructor-args $(cast abi-encode "constructor(uint256,uint256,address,address)" \
  10000000000 1000000000000 \
  0x7a250d5630B4cF539739dF2C5dAcb4c659F2488D \
  0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238)
```

## 🔧 Interaction Guide

### Main Functions

#### 1. Deposit ETH

```solidity
// Deposit ETH and receive equivalent in USDC
kipuBank.depositETH{value: 1 ether}();
```

#### 2. Deposit ERC20 Tokens

```solidity
// 1. Approve token
IERC20(tokenAddress).approve(address(kipuBank), amount);

// 2. Deposit
kipuBank.depositToken(tokenAddress, amount);
```

#### 3. Request Withdrawal

```solidity
// Start withdrawal process (requires 24h wait)
kipuBank.requestWithdraw(amountUSDC);
```

#### 4. Execute Withdrawal

```solidity
// After 24h, complete withdrawal
kipuBank.withdraw();
```

### Query Functions

```solidity
// View user balance
uint256 balance = kipuBank.getUserBalance(userAddress);

// Estimate USDC that would be received for a deposit
uint256 estimate = kipuBank.estimateUSDCOut(tokenAddress, amount);

// Check if a token is supported
bool supported = kipuBank.isTokenSupported(tokenAddress);
```

### Administrative Functions (Admin Only)

```solidity
// Add support for new token
kipuBank.addSupportedToken(tokenAddress, "TOKEN_SYMBOL");

// Remove token support
kipuBank.removeSupportedToken(tokenAddress);

// Update withdrawal limit
kipuBank.updateWithdrawLimit(newLimit);
```

## 🏗️ Design Decisions and Trade-offs

### Chosen Architecture: Centralized Bank with Automatic Conversion

**✅ Advantages:**

- **Stability:** All funds in USDC reduce volatility
- **Simplicity:** Single unit of account for all users
- **Gas efficiency:** Automatic conversion in one transaction
- **Improved UX:** Users don't need to manage multiple tokens

**⚠️ Trade-offs:**

- **Uniswap dependency:** Risk of liquidity or price manipulation
- **Partial centralization:** Administrators control supported tokens
- **Inevitable slippage:** Losses on each conversion (mitigated with 1% max)
- **No yield farming:** Funds don't generate additional returns

### Uniswap V2 vs V3

**Why V2?**

- **Simplicity:** Simpler and more predictable interface
- **Guaranteed liquidity:** Deeper pools for main pairs
- **Less complexity:** No need for price range management
- **Smaller attack surface:** Fewer failure vectors

### Limits and Restrictions

**24h timelock withdrawals:**

- **Rationale:** Prevents panic attacks and allows emergency response
- **Trade-off:** Lower immediate liquidity vs higher security

**Maximum bank capacity:**

- **Rationale:** Systemic risk control and gradual scalability
- **Trade-off:** Limited growth vs risk management

## 🛡️ Threat Analysis and Security

### Identified Vulnerabilities

#### 🔴 CRITICAL (Require immediate attention)

1. **Oracle Price Manipulation**

   - **Risk:** Price manipulation in Uniswap to exploit conversions
   - **Current mitigation:** Slippage protection (1%)
   - **Recommendation:** Implement secondary oracle (Chainlink) and TWAP

2. **Admin Key Compromise**

   - **Risk:** If admin private key is compromised
   - **Current mitigation:** AccessControl with separate roles
   - **Recommendation:** Implement multisig and timelock for critical functions

3. **Uniswap V2 Dependency**
   - **Risk:** Failure or exploit in Uniswap affects entire protocol
   - **Current mitigation:** None
   - **Recommendation:** DEX aggregator or multiple DEXs as fallback

#### 🟡 MEDIUM (Important but not critical)

4. **MEV Extraction**

   - **Risk:** Bots can extract value from user transactions
   - **Current mitigation:** Basic slippage protection
   - **Recommendation:** Integration with Flashbots Protect

5. **Token Approval Race Conditions**

   - **Risk:** Users can lose funds due to poorly managed approvals
   - **Current mitigation:** SafeERC20
   - **Recommendation:** Implement approve-by-signature or permit

6. **Gas Price Attacks**
   - **Risk:** Attacks that increase transaction costs
   - **Current mitigation:** None specific
   - **Recommendation:** Gas limits and batch operations

#### 🟢 LOW (Monitoring recommended)

7. **Rounding Errors**

   - **Risk:** Minor losses due to rounding in conversions
   - **Current mitigation:** Use of appropriate decimals
   - **Impact:** Minimal (<0.01% per transaction)

8. **Block Timestamp Manipulation**
   - **Risk:** Miners can manipulate timestamps to affect withdraw timing
   - **Current mitigation:** 24h is sufficiently long
   - **Impact:** Low (max 15 min difference)

### Steps Towards Maturity

#### Short Term (1-2 months)

- [ ] Implement multisig for administrative functions
- [ ] Add secondary oracle (Chainlink) for prices
- [ ] Expand test suite (target: >95% coverage)
- [ ] Professional security audit

#### Medium Term (3-6 months)

- [ ] Implement TWAP for manipulation resistance
- [ ] Decentralized governance system
- [ ] Integration with multiple DEXs
- [ ] Bug bounty program

#### Long Term (6+ months)

- [ ] Layer 2 deployment (Arbitrum/Polygon)
- [ ] Yield farming integration
- [ ] Cross-chain functionality
- [ ] Complete DAO governance

## 🧪 Test Coverage

### Implemented Tests

#### ✅ Core Functionality (80% coverage)

- **ETH Deposits:** Correct conversion, events emitted, balance updated
- **Token Deposits:** Approval, transfer, conversion, validations
- **Withdrawals:** Timelock, limits, sufficient balance
- **Token Management:** Add/remove supported tokens

#### ✅ Basic Security (60% coverage)

- **Reentrancy protection:** Tests with malicious contracts
- **Access control:** Role and permission verification
- **Input validation:** Zero values, exceeded limits

#### ⚠️ Areas with Limited Coverage

1. **Integration Tests (30% coverage)**

   - Complex interactions with Uniswap
   - Extreme liquidity scenarios
   - Multi-user concurrent operations

2. **Edge Cases (40% coverage)**

   - Tokens with non-standard decimals
   - Tokens with transfer fees
   - Token prices reaching zero

3. **Failure Scenarios (20% coverage)**
   - Uniswap router failures
   - Out-of-gas scenarios
   - Network congestion effects

### Missing Tests (Critical)

- **Fuzzing tests:** To find edge cases automatically
- **Load testing:** Behavior under high concurrency
- **Upgrade testing:** If proxy pattern is implemented
- **Economic attacks:** Economic manipulation scenarios

## 🔬 Testing Methods

### Run Tests

```bash
# Run entire suite
forge test

# Tests with verbosity
forge test -vvv

# Specific tests
forge test --match-test testDepositETH

# Generate coverage report
forge coverage
```