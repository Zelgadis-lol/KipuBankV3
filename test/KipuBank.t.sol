// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/KipuBank.sol";
import "@openzeppelin/contracts/token/ERC20/ERC20.sol";

// Mock USDC token para testing
contract MockUSDC is ERC20 {
    constructor() ERC20("Mock USDC", "USDC") {
        _mint(msg.sender, 1000000 * 10**6); // 1M USDC
    }

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

// Mock ERC20 token para testing
contract MockToken is ERC20 {
    constructor(string memory name, string memory symbol) ERC20(name, symbol) {
        _mint(msg.sender, 1000000 * 10**18); // 1M tokens
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

// Mock Uniswap V2 Router para testing
contract MockUniswapRouter {
    address public immutable WETH;
    MockUSDC public immutable usdc;
    address public immutable factoryAddress;
    
    constructor(address _weth, address _usdc, address _factory) {
        WETH = _weth;
        usdc = MockUSDC(_usdc);
        factoryAddress = _factory;
    }

    function factory() external view returns (address) {
        return factoryAddress;
    }

    function swapExactETHForTokens(
        uint amountOutMin,
        address[] calldata path,
        address to,
        uint /* deadline */
    ) external payable returns (uint[] memory amounts) {
        require(path[0] == WETH, "Invalid path");
        require(path[1] == address(usdc), "Invalid path");
        
        // Simple conversion: 1 ETH = 2000 USDC
        uint256 usdcAmount = (msg.value * 2000 * 10**6) / 10**18;
        require(usdcAmount >= amountOutMin, "Insufficient output");
        
        usdc.mint(to, usdcAmount);
        
        amounts = new uint[](2);
        amounts[0] = msg.value;
        amounts[1] = usdcAmount;
    }

    function swapExactTokensForTokens(
        uint amountIn,
        uint amountOutMin,
        address[] calldata path,
        address to,
        uint /* deadline */
    ) external returns (uint[] memory amounts) {
        require(path[1] == address(usdc), "Invalid path");
        
        // Transfer input token from sender
        IERC20(path[0]).transferFrom(msg.sender, address(this), amountIn);
        
        // Simple conversion: 1 token = 1 USDC
        uint256 usdcAmount = amountIn * 10**6 / 10**18;
        require(usdcAmount >= amountOutMin, "Insufficient output");
        
        usdc.mint(to, usdcAmount);
        
        amounts = new uint[](2);
        amounts[0] = amountIn;
        amounts[1] = usdcAmount;
    }

    function getAmountsOut(uint amountIn, address[] calldata path)
        external view returns (uint[] memory amounts) {
        amounts = new uint[](2);
        amounts[0] = amountIn;
        
        if (path[0] == WETH && path[1] == address(usdc)) {
            // 1 ETH = 2000 USDC
            amounts[1] = (amountIn * 2000 * 10**6) / 10**18;
        } else {
            // 1 token = 1 USDC
            amounts[1] = amountIn * 10**6 / 10**18;
        }
    }
}

// Mock Uniswap Factory
contract MockUniswapFactory {
    mapping(address => mapping(address => address)) public pairs;
    
    function setPair(address tokenA, address tokenB, address pair) external {
        pairs[tokenA][tokenB] = pair;
        pairs[tokenB][tokenA] = pair;
    }
    
    function getPair(address tokenA, address tokenB) external view returns (address) {
        return pairs[tokenA][tokenB];
    }
}

contract KipuBankTest is Test {
    KipuBank public bank;
    MockUSDC public usdc;
    MockToken public testToken;
    MockUniswapRouter public router;
    MockUniswapFactory public factory;
    
    address public owner = address(this);
    address public user1 = address(0x1);
    address public user2 = address(0x2);
    address public weth = address(0x3);
    
    uint256 public constant WITHDRAW_LIMIT = 10000 * 10**6; // 10k USDC
    uint256 public constant BANK_CAP = 1000000 * 10**6; // 1M USDC
    
    event Deposit(address indexed user, address indexed token, uint256 amount, uint256 amountUSDC, uint256 newBalance);
    event WithdrawRequested(address indexed user, uint256 amount);
    event WithdrawCompleted(address indexed user, uint256 amount);
    event TokenAdded(address indexed token, bool requiresSwap);
    
    function setUp() public {
        // Deploy mock tokens
        usdc = new MockUSDC();
        testToken = new MockToken("Test Token", "TEST");
        
        // Deploy mock Uniswap contracts
        factory = new MockUniswapFactory();
        router = new MockUniswapRouter(weth, address(usdc), address(factory));
        
        // Set up pair for testToken-USDC
        factory.setPair(address(testToken), address(usdc), address(0x123));
        
        // Deploy KipuBank
        bank = new KipuBank(
            WITHDRAW_LIMIT,
            BANK_CAP,
            address(router),
            address(usdc)
        );
        
        // Set up balances
        vm.deal(user1, 10 ether);
        vm.deal(user2, 10 ether);
        usdc.mint(address(router), 1000000 * 10**6);
        testToken.transfer(user1, 1000 * 10**18);
        usdc.transfer(user1, 10000 * 10**6);
    }

    // Test constructor
    function testConstructor() public {
        assertEq(bank.WITHDRAW_LIMIT_USDC(), WITHDRAW_LIMIT);
        assertEq(bank.bankCap(), BANK_CAP);
        assertEq(address(bank.uniswapRouter()), address(router));
        assertEq(bank.USDC(), address(usdc));
        
        // Check roles
        assertTrue(bank.hasRole(bank.DEFAULT_ADMIN_ROLE(), owner));
        assertTrue(bank.hasRole(bank.ADMIN_ROLE(), owner));
        assertTrue(bank.hasRole(bank.MANAGER_ROLE(), owner));
    }

    // Test ETH deposit
    function testDepositETH() public {
        uint256 ethAmount = 1 ether;
        uint256 expectedUSDC = 2000 * 10**6; // 1 ETH = 2000 USDC
        
        vm.expectEmit(true, true, false, true);
        emit Deposit(user1, address(0), ethAmount, expectedUSDC, expectedUSDC);
        
        vm.prank(user1);
        bank.depositETH{value: ethAmount}();
        
        assertEq(bank.balanceOf(user1), expectedUSDC);
        assertEq(bank.s_totalDepositedUSDC(), expectedUSDC);
        assertEq(bank.s_depositCount(), 1);
    }

    // Test USDC deposit
    function testDepositUSDC() public {
        uint256 usdcAmount = 1000 * 10**6; // 1000 USDC
        
        vm.startPrank(user1);
        usdc.approve(address(bank), usdcAmount);
        
        vm.expectEmit(true, true, false, true);
        emit Deposit(user1, address(usdc), usdcAmount, usdcAmount, usdcAmount);
        
        bank.depositToken(address(usdc), usdcAmount);
        vm.stopPrank();
        
        assertEq(bank.balanceOf(user1), usdcAmount);
        assertEq(bank.s_totalDepositedUSDC(), usdcAmount);
    }

    // Test token deposit with swap
    function testDepositTokenWithSwap() public {
        uint256 tokenAmount = 1000 * 10**18; // 1000 tokens
        uint256 expectedUSDC = 1000 * 10**6; // 1000 USDC
        
        // Add test token to bank
        bank.addToken(address(testToken), true);
        
        vm.startPrank(user1);
        testToken.approve(address(bank), tokenAmount);
        
        vm.expectEmit(true, true, false, true);
        emit Deposit(user1, address(testToken), tokenAmount, expectedUSDC, expectedUSDC);
        
        bank.depositToken(address(testToken), tokenAmount);
        vm.stopPrank();
        
        assertEq(bank.balanceOf(user1), expectedUSDC);
    }

    // Test withdrawal request
    function testRequestWithdraw() public {
        // First deposit some USDC
        uint256 depositAmount = 5000 * 10**6;
        vm.startPrank(user1);
        usdc.approve(address(bank), depositAmount);
        bank.depositToken(address(usdc), depositAmount);
        
        // Request withdrawal
        uint256 withdrawAmount = 1000 * 10**6;
        
        vm.expectEmit(true, false, false, true);
        emit WithdrawRequested(user1, withdrawAmount);
        
        bank.requestWithdraw(withdrawAmount);
        vm.stopPrank();
        
        assertEq(bank.balanceOf(user1), depositAmount - withdrawAmount);
        assertEq(bank.pendingWithdrawalOf(user1), withdrawAmount);
        assertEq(bank.s_withdrawCount(), 1);
    }

    // Test withdrawal completion
    function testWithdraw() public {
        // Setup: deposit and request withdrawal
        uint256 depositAmount = 5000 * 10**6;
        uint256 withdrawAmount = 1000 * 10**6;
        
        vm.startPrank(user1);
        usdc.approve(address(bank), depositAmount);
        bank.depositToken(address(usdc), depositAmount);
        bank.requestWithdraw(withdrawAmount);
        
        uint256 balanceBefore = usdc.balanceOf(user1);
        
        vm.expectEmit(true, false, false, true);
        emit WithdrawCompleted(user1, withdrawAmount);
        
        bank.withdraw();
        vm.stopPrank();
        
        assertEq(bank.pendingWithdrawalOf(user1), 0);
        assertEq(usdc.balanceOf(user1), balanceBefore + withdrawAmount);
    }

    // Test adding token
    function testAddToken() public {
        vm.expectEmit(true, false, false, true);
        emit TokenAdded(address(testToken), true);
        
        bank.addToken(address(testToken), true);
        
        assertTrue(bank.isTokenSupported(address(testToken)));
        
        (uint8 decimals, bool isSupported, bool requiresSwap) = bank.getTokenInfo(address(testToken));
        assertEq(decimals, 18);
        assertTrue(isSupported);
        assertTrue(requiresSwap);
    }

    // Test removing token
    function testRemoveToken() public {
        // First add token
        bank.addToken(address(testToken), true);
        assertTrue(bank.isTokenSupported(address(testToken)));
        
        // Then remove it
        bank.removeToken(address(testToken));
        assertFalse(bank.isTokenSupported(address(testToken)));
    }

    // Test estimate USDC output
    function testEstimateUSDCOut() public {
        bank.addToken(address(testToken), true);
        
        uint256 tokenAmount = 1000 * 10**18;
        uint256 estimate = bank.estimateUSDCOut(address(testToken), tokenAmount);
        
        assertEq(estimate, 1000 * 10**6); // 1000 USDC
    }

    // Test view functions
    function testViewFunctions() public {
        // Test initial states
        assertEq(bank.balanceOf(user1), 0);
        assertEq(bank.pendingWithdrawalOf(user1), 0);
        assertEq(bank.s_totalDepositedUSDC(), 0);
        assertEq(bank.s_depositCount(), 0);
        assertEq(bank.s_withdrawCount(), 0);
        
        // Test token support
        assertTrue(bank.isTokenSupported(address(0))); // ETH
        assertTrue(bank.isTokenSupported(address(usdc))); // USDC
        assertFalse(bank.isTokenSupported(address(testToken))); // Not added yet
    }

    // Test error cases
    function test_RevertWhen_ZeroDeposit() public {
        vm.expectRevert(KipuBank.NonZeroRequired.selector);
        vm.prank(user1);
        bank.depositETH{value: 0}();
    }

    function test_RevertWhen_UnsupportedToken() public {
        vm.expectRevert(abi.encodeWithSelector(KipuBank.TokenNotSupported.selector, address(testToken)));
        vm.prank(user1);
        bank.depositToken(address(testToken), 1000);
    }

    function test_RevertWhen_InsufficientBalance() public {
        vm.expectRevert(abi.encodeWithSelector(KipuBank.InsufficientBalance.selector, 0, 1000 * 10**6));
        vm.prank(user1);
        bank.requestWithdraw(1000 * 10**6); // No balance
    }

    function test_RevertWhen_NoPendingWithdrawal() public {
        vm.expectRevert(KipuBank.NoPendingWithdrawal.selector);
        vm.prank(user1);
        bank.withdraw(); // No pending withdrawal
    }

    function test_RevertWhen_BankCapExceeded() public {
        // Try to deposit amount that would exceed bank cap
        uint256 ethAmount = 501 ether; // This should give more than BANK_CAP in USDC
        uint256 expectedUSDC = ethAmount * 2000 * 10**6 / 10**18; // Convert to USDC
        
        vm.deal(user1, ethAmount);
        vm.expectRevert(abi.encodeWithSelector(KipuBank.BankCapExceeded.selector, expectedUSDC, BANK_CAP));
        vm.prank(user1);
        bank.depositETH{value: ethAmount}();
    }

    // Test receive function
    function testReceive() public {
        uint256 ethAmount = 1 ether;
        uint256 expectedUSDC = 2000 * 10**6;
        
        vm.prank(user1);
        (bool success, ) = address(bank).call{value: ethAmount}("");
        
        assertTrue(success);
        assertEq(bank.balanceOf(user1), expectedUSDC);
    }
}