// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";


// Uniswap V2 interfaces
interface IUniswapV2Router02 {
    function factory() external pure returns (address);
    function WETH() external pure returns (address);
    
    function swapExactETHForTokens(
        uint amountOutMin,
        address[] calldata path,
        address to,
        uint deadline
    ) external payable returns (uint[] memory amounts);
    
    function swapExactTokensForTokens(
        uint amountIn,
        uint amountOutMin,
        address[] calldata path,
        address to,
        uint deadline
    ) external returns (uint[] memory amounts);
    
    function getAmountsOut(uint amountIn, address[] calldata path)
        external view returns (uint[] memory amounts);
}

interface IUniswapV2Factory {
    function getPair(address tokenA, address tokenB) external view returns (address pair);
}

/**
 * @title KipuBank
 * @notice Multi-token bank with Uniswap V2 integration and USDC accounting
 * @dev Implements AccessControl and ReentrancyGuard from OpenZeppelin
 * @dev Uses Uniswap V2 for automatic token swaps to USDC
 */
contract KipuBank is AccessControl, ReentrancyGuard {
    using SafeERC20 for IERC20;

    /// @notice Stores user balance and pending withdrawal information
    /// @dev Used in nested mapping for multi-token accounting
    struct UserBalance {
        uint256 balance;
        uint256 pendingWithdrawal;
    }

    /// @notice Stores token configuration
    /// @dev Contains token metadata and support status
    struct TokenInfo {
        uint8 decimals;
        bool isSupported;
        bool requiresSwap; // true if token needs to be swapped to USDC
    }

    /// @notice Role identifier for administrators with full permissions
    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    
    /// @notice Role identifier for managers with operational permissions
    bytes32 public constant MANAGER_ROLE = keccak256("MANAGER_ROLE");

    /// @notice Decimal precision for USDC accounting
    uint8 private constant USDC_DECIMALS = 6;
    
    /// @notice Address representation for native ETH
    address private constant NATIVE_ETH = address(0);
    
    /// @notice Maximum USDC value allowed per withdrawal request
    uint256 public immutable WITHDRAW_LIMIT_USDC;
    
    /// @notice Maximum total USDC value the bank can hold (bank cap)
    uint256 public immutable bankCap;
    
    /// @notice Uniswap V2 Router address
    IUniswapV2Router02 public immutable uniswapRouter;
    
    /// @notice USDC token address
    address public immutable USDC;

    /// @notice User balances in USDC (all balances are converted and stored as USDC)
    /// @dev Maps user address to USDC balance
    mapping(address => UserBalance) private s_userBalances;
    
    /// @notice Mapping of token addresses to their configuration
    /// @dev Stores decimals, support status, and swap requirements
    mapping(address => TokenInfo) private s_tokenInfo;
    
    /// @notice Total USDC deposited in the bank (in USDC with 6 decimals)
    /// @dev Updated on deposits and withdrawals
    uint256 public s_totalDepositedUSDC;
    
    /// @notice Counter for total number of deposits
    /// @dev Incremented on each successful deposit
    uint256 public s_depositCount;
    
    /// @notice Counter for total number of withdrawal requests
    /// @dev Incremented on each withdrawal request
    uint256 public s_withdrawCount;

    /// @notice Emitted when a user deposits tokens
    /// @param user Address of the user making the deposit
    /// @param token Address of the deposited token (address(0) for ETH)
    /// @param amount Amount of tokens deposited (in token decimals)
    /// @param amountUSDC Value in USDC (6 decimals)
    /// @param newBalance User's new balance after deposit
    event Deposit(address indexed user, address indexed token, uint256 amount, uint256 amountUSDC, uint256 newBalance);
    
    /// @notice Emitted when a token is swapped via Uniswap
    /// @param user Address of the user
    /// @param tokenIn Address of the input token
    /// @param tokenOut Address of the output token (USDC)
    /// @param amountIn Amount of input tokens
    /// @param amountOut Amount of output tokens received
    event TokenSwapped(address indexed user, address indexed tokenIn, address indexed tokenOut, uint256 amountIn, uint256 amountOut);
    
    /// @notice Emitted when a user requests a withdrawal
    /// @param user Address of the user requesting withdrawal
    /// @param amount Amount requested in USDC (6 decimals)
    event WithdrawRequested(address indexed user, uint256 amount);
    
    /// @notice Emitted when a withdrawal is completed
    /// @param user Address of the user receiving funds
    /// @param amount Amount withdrawn in USDC (6 decimals)
    event WithdrawCompleted(address indexed user, uint256 amount);
    
    /// @notice Emitted when a new token is added to the bank
    /// @param token Address of the added token
    /// @param requiresSwap Whether the token requires swap to USDC
    event TokenAdded(address indexed token, bool requiresSwap);
    
    /// @notice Emitted when a token is removed from the bank
    /// @param token Address of the removed token
    event TokenRemoved(address indexed token);

    /// @notice Thrown when a zero value is provided where non-zero is required
    error NonZeroRequired();
    
    /// @notice Thrown when user has insufficient balance for operation
    /// @param available Current available balance
    /// @param required Required amount for operation
    error InsufficientBalance(uint256 available, uint256 required);
    
    /// @notice Thrown when deposit would exceed bank capacity
    /// @param attempted Total USDC value after deposit
    /// @param cap Maximum allowed bank capacity
    error BankCapExceeded(uint256 attempted, uint256 cap);
    
    /// @notice Thrown when withdrawal amount exceeds limit
    /// @param attempted Withdrawal amount in USDC
    /// @param limit Maximum allowed withdrawal in USDC
    error WithdrawLimitExceeded(uint256 attempted, uint256 limit);
    
    /// @notice Thrown when attempting to withdraw with no pending amount
    error NoPendingWithdrawal();
    
    /// @notice Thrown when a transfer operation fails
    error TransferFailed();
    
    /// @notice Thrown when token is not supported by the bank
    /// @param token Address of the unsupported token
    error TokenNotSupported(address token);
    
    /// @notice Thrown when attempting to add an already supported token
    /// @param token Address of the token
    error TokenAlreadySupported(address token);
    
    /// @notice Thrown when an invalid address is provided
    error InvalidAddress();
    
    /// @notice Thrown when no Uniswap pair exists for token swap
    /// @param token Address of the token without pair
    error NoPairExists(address token);
    
    /// @notice Thrown when swap results in insufficient output
    /// @param received Amount received from swap
    /// @param minimum Minimum amount expected
    error InsufficientSwapOutput(uint256 received, uint256 minimum);
    
    /// @notice Thrown when slippage is too high
    error SlippageTooHigh();

    /// @notice Ensures the provided amount is non-zero
    /// @param amount The amount to validate
    modifier nonZero(uint256 amount) {
        if (amount == 0) revert NonZeroRequired();
        _;
    }

    /// @notice Ensures the token is supported by the bank
    /// @param token The token address to validate
    modifier onlySupportedToken(address token) {
        if (!s_tokenInfo[token].isSupported) revert TokenNotSupported(token);
        _;
    }

    /// @notice Initializes the bank with limits and Uniswap integration
    /// @param withdrawLimitUSDC Maximum withdrawal amount in USDC (6 decimals)
    /// @param _bankCap Maximum total deposits in USDC (6 decimals)
    /// @param _uniswapRouter Uniswap V2 Router address
    /// @param _usdc USDC token address
    constructor(uint256 withdrawLimitUSDC, uint256 _bankCap, address _uniswapRouter, address _usdc) {
        if (_uniswapRouter == address(0) || _usdc == address(0)) revert InvalidAddress();
        
        WITHDRAW_LIMIT_USDC = withdrawLimitUSDC;
        bankCap = _bankCap;
        uniswapRouter = IUniswapV2Router02(_uniswapRouter);
        USDC = _usdc;

        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _grantRole(ADMIN_ROLE, msg.sender);
        _grantRole(MANAGER_ROLE, msg.sender);

        // Add ETH as supported token (requires swap to USDC)
        _addToken(NATIVE_ETH, true);
        // Add USDC as supported token (no swap required)
        _addToken(_usdc, false);
    }

    /// @notice Deposits ETH into the bank (automatically swapped to USDC)
    /// @dev Uses msg.value as deposit amount, swaps to USDC via Uniswap
    function depositETH() external payable nonReentrant nonZero(msg.value) {
        uint256 usdcAmount = _swapETHToUSDC(msg.value);
        _deposit(msg.sender, NATIVE_ETH, msg.value, usdcAmount);
    }

    /// @notice Deposits ERC20 tokens into the bank
    /// @param token Address of the ERC20 token to deposit
    /// @param amount Amount of tokens to deposit (in token decimals)
    /// @dev Requires prior token approval, swaps to USDC if needed
    function depositToken(address token, uint256 amount) external nonReentrant nonZero(amount) onlySupportedToken(token) {
        if (token == NATIVE_ETH) revert InvalidAddress();

        IERC20(token).safeTransferFrom(msg.sender, address(this), amount);

        uint256 usdcAmount;
        if (token == USDC) {
            // Direct USDC deposit
            usdcAmount = amount;
        } else {
            // Swap token to USDC
            usdcAmount = _swapTokenToUSDC(token, amount);
        }

        _deposit(msg.sender, token, amount, usdcAmount);
    }

    /// @notice Requests withdrawal of USDC from user balance
    /// @param amount Amount of USDC to withdraw (in USDC decimals)
    /// @dev Creates pending withdrawal, actual transfer in withdraw()
    function requestWithdraw(uint256 amount) external nonReentrant nonZero(amount) {
        _requestWithdraw(msg.sender, amount);
    }

    /// @notice Completes pending USDC withdrawal
    /// @dev Transfers pending USDC to user using SafeERC20
    function withdraw() external nonReentrant {
        _withdraw(msg.sender);
    }

    /// @notice Adds a new ERC20 token to the bank
    /// @param token Address of the ERC20 token contract
    /// @param requiresSwap Whether the token requires swap to USDC
    /// @dev Only callable by ADMIN_ROLE, validates Uniswap pair exists if swap required
    function addToken(address token, bool requiresSwap) external onlyRole(ADMIN_ROLE) {
        if (token == NATIVE_ETH || token == address(0)) revert InvalidAddress();
        if (token == USDC) revert InvalidAddress(); // USDC already added in constructor
        _addToken(token, requiresSwap);
    }

    /// @notice Removes a token from the bank's supported list
    /// @param token Address of the token to remove
    /// @dev Only callable by ADMIN_ROLE, cannot remove ETH or USDC
    function removeToken(address token) external onlyRole(ADMIN_ROLE) {
        if (token == NATIVE_ETH || token == USDC) revert InvalidAddress();
        if (!s_tokenInfo[token].isSupported) revert TokenNotSupported(token);

        s_tokenInfo[token].isSupported = false;

        emit TokenRemoved(token);
    }

    /// @notice Returns user's USDC balance
    /// @param user Address of the user
    /// @return User's current balance in USDC (6 decimals)
    function balanceOf(address user) external view returns (uint256) {
        return s_userBalances[user].balance;
    }

    /// @notice Returns user's pending withdrawal amount
    /// @param user Address of the user
    /// @return Pending withdrawal amount in USDC (6 decimals)
    function pendingWithdrawalOf(address user) external view returns (uint256) {
        return s_userBalances[user].pendingWithdrawal;
    }

    /// @notice Checks if a token is supported by the bank
    /// @param token Address of the token to check
    /// @return True if token is supported, false otherwise
    function isTokenSupported(address token) external view returns (bool) {
        return s_tokenInfo[token].isSupported;
    }

    /// @notice Returns detailed information about a token
    /// @param token Address of the token
    /// @return decimals Number of decimals for the token
    /// @return isSupported Whether the token is currently supported
    /// @return requiresSwap Whether the token requires swap to USDC
    function getTokenInfo(address token) external view onlySupportedToken(token) returns (uint8 decimals, bool isSupported, bool requiresSwap) {
        TokenInfo memory info = s_tokenInfo[token];
        return (info.decimals, info.isSupported, info.requiresSwap);
    }

    /// @notice Estimates USDC amount for a token deposit
    /// @param token Address of the token
    /// @param amount Amount in token decimals
    /// @return Estimated USDC amount (6 decimals)
    function estimateUSDCOut(address token, uint256 amount) external view onlySupportedToken(token) returns (uint256) {
        if (token == USDC) {
            return amount;
        } else if (token == NATIVE_ETH) {
            return _getETHToUSDCEstimate(amount);
        } else {
            return _getTokenToUSDCEstimate(token, amount);
        }
    }

    /// @notice Internal function to add a token with Uniswap pair validation
    /// @param token Address of the token to add
    /// @param requiresSwap Whether the token requires swap to USDC
    /// @dev Validates Uniswap pair exists if swap required, queries token decimals
    function _addToken(address token, bool requiresSwap) internal {
        if (s_tokenInfo[token].isSupported) revert TokenAlreadySupported(token);

        // Validate Uniswap pair exists if swap is required
        if (requiresSwap && token != NATIVE_ETH) {
            IUniswapV2Factory factory = IUniswapV2Factory(uniswapRouter.factory());
            address pair = factory.getPair(token, USDC);
            if (pair == address(0)) revert NoPairExists(token);
        }

        uint8 tokenDecimals = (token == NATIVE_ETH) ? 18 : IERC20Metadata(token).decimals();

        s_tokenInfo[token] = TokenInfo({
            decimals: tokenDecimals,
            isSupported: true,
            requiresSwap: requiresSwap
        });

        emit TokenAdded(token, requiresSwap);
    }

    /// @notice Internal function to process deposits
    /// @param user Address of the depositor
    /// @param token Address of the token being deposited
    /// @param amount Amount being deposited (in token decimals)
    /// @param usdcAmount Amount in USDC after swap (if applicable)
    /// @dev Checks bank cap, updates USDC balances
    function _deposit(address user, address token, uint256 amount, uint256 usdcAmount) internal onlySupportedToken(token) {
        uint256 newTotalUSDC = s_totalDepositedUSDC + usdcAmount;

        if (newTotalUSDC > bankCap) revert BankCapExceeded(newTotalUSDC, bankCap);

        UserBalance storage userBalance = s_userBalances[user];
        
        unchecked {
            userBalance.balance += usdcAmount;
            s_totalDepositedUSDC = newTotalUSDC;
        }
        
        s_depositCount++;

        emit Deposit(user, token, amount, usdcAmount, userBalance.balance);
    }

    /// @notice Internal function to process withdrawal requests
    /// @param user Address of the user requesting withdrawal
    /// @param amount Amount to withdraw in USDC (6 decimals)
    /// @dev Validates balance, checks limits, creates pending withdrawal
    function _requestWithdraw(address user, uint256 amount) internal {
        UserBalance storage userBalance = s_userBalances[user];

        if (userBalance.balance < amount) revert InsufficientBalance(userBalance.balance, amount);
        if (amount > WITHDRAW_LIMIT_USDC) revert WithdrawLimitExceeded(amount, WITHDRAW_LIMIT_USDC);

        unchecked {
            userBalance.balance -= amount;
            userBalance.pendingWithdrawal += amount;
            s_totalDepositedUSDC -= amount;
        }
        
        s_withdrawCount++;

        emit WithdrawRequested(user, amount);
    }

    /// @notice Internal function to complete withdrawals
    /// @param user Address of the user receiving funds
    /// @dev Transfers pending USDC amount using SafeERC20
    function _withdraw(address user) internal {
        UserBalance storage userBalance = s_userBalances[user];
        uint256 amount = userBalance.pendingWithdrawal;

        if (amount == 0) revert NoPendingWithdrawal();

        unchecked {
            userBalance.pendingWithdrawal = 0;
        }

        IERC20(USDC).safeTransfer(user, amount);

        emit WithdrawCompleted(user, amount);
    }

    /// @notice Internal function to swap ETH to USDC via Uniswap V2
    /// @param ethAmount Amount of ETH to swap
    /// @return usdcAmount Amount of USDC received
    function _swapETHToUSDC(uint256 ethAmount) internal returns (uint256 usdcAmount) {
        address[] memory path = new address[](2);
        path[0] = uniswapRouter.WETH();
        path[1] = USDC;
        
        uint256[] memory amountsOut = uniswapRouter.getAmountsOut(ethAmount, path);
        uint256 expectedUSDC = amountsOut[1];
        
        // Apply 1% slippage tolerance
        uint256 minUSDC = (expectedUSDC * 99) / 100;
        
        uint256[] memory amounts = uniswapRouter.swapExactETHForTokens{value: ethAmount}(
            minUSDC,
            path,
            address(this),
            block.timestamp + 600 // 10 minutes deadline
        );
        
        usdcAmount = amounts[1];
        
        emit TokenSwapped(msg.sender, NATIVE_ETH, USDC, ethAmount, usdcAmount);
    }

    /// @notice Internal function to swap ERC20 token to USDC via Uniswap V2
    /// @param token Address of the token to swap
    /// @param amount Amount of token to swap
    /// @return usdcAmount Amount of USDC received
    function _swapTokenToUSDC(address token, uint256 amount) internal returns (uint256 usdcAmount) {
        // Approve router to spend tokens
        IERC20(token).forceApprove(address(uniswapRouter), amount);
        
        address[] memory path = new address[](2);
        path[0] = token;
        path[1] = USDC;
        
        uint256[] memory amountsOut = uniswapRouter.getAmountsOut(amount, path);
        uint256 expectedUSDC = amountsOut[1];
        
        // Apply 1% slippage tolerance
        uint256 minUSDC = (expectedUSDC * 99) / 100;
        
        uint256[] memory amounts = uniswapRouter.swapExactTokensForTokens(
            amount,
            minUSDC,
            path,
            address(this),
            block.timestamp + 600 // 10 minutes deadline
        );
        
        usdcAmount = amounts[1];
        
        emit TokenSwapped(msg.sender, token, USDC, amount, usdcAmount);
    }

    /// @notice Internal function to estimate ETH to USDC swap output
    /// @param ethAmount Amount of ETH
    /// @return Estimated USDC amount
    function _getETHToUSDCEstimate(uint256 ethAmount) internal view returns (uint256) {
        address[] memory path = new address[](2);
        path[0] = uniswapRouter.WETH();
        path[1] = USDC;
        
        uint256[] memory amountsOut = uniswapRouter.getAmountsOut(ethAmount, path);
        return amountsOut[1];
    }

    /// @notice Internal function to estimate token to USDC swap output
    /// @param token Address of the token
    /// @param amount Amount of token
    /// @return Estimated USDC amount
    function _getTokenToUSDCEstimate(address token, uint256 amount) internal view returns (uint256) {
        address[] memory path = new address[](2);
        path[0] = token;
        path[1] = USDC;
        
        uint256[] memory amountsOut = uniswapRouter.getAmountsOut(amount, path);
        return amountsOut[1];
    }

    /// @notice Receives ETH and automatically deposits it (swapped to USDC)
    /// @dev Fallback function for direct ETH transfers
    receive() external payable {
        if (msg.value > 0) {
            uint256 usdcAmount = _swapETHToUSDC(msg.value);
            _deposit(msg.sender, NATIVE_ETH, msg.value, usdcAmount);
        }
    }

    /// @notice Fallback function that deposits ETH
    /// @dev Called when no other function matches
    fallback() external payable {
        if (msg.value > 0) {
            uint256 usdcAmount = _swapETHToUSDC(msg.value);
            _deposit(msg.sender, NATIVE_ETH, msg.value, usdcAmount);
        }
    }
}
