// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Script.sol";
import "../src/KipuBank.sol";

contract DeployKipuBank is Script {
    // Sepolia testnet addresses
    address constant UNISWAP_V2_ROUTER = 0x7a250d5630B4cF539739dF2C5dAcb4c659F2488D;
    address constant USDC_SEPOLIA = 0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238;
    
    // Bank configuration
    uint256 constant WITHDRAW_LIMIT = 10000 * 10**6; // 10,000 USDC
    uint256 constant BANK_CAP = 1000000 * 10**6; // 1,000,000 USDC
    
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        
        vm.startBroadcast(deployerPrivateKey);
        
        // Deploy KipuBank
        KipuBank kipuBank = new KipuBank(
            WITHDRAW_LIMIT,
            BANK_CAP,
            UNISWAP_V2_ROUTER,
            USDC_SEPOLIA
        );
        
        vm.stopBroadcast();
        
        console.log("KipuBank deployed to:", address(kipuBank));
        console.log("Uniswap Router:", UNISWAP_V2_ROUTER);
        console.log("USDC Address:", USDC_SEPOLIA);
        console.log("Withdraw Limit:", WITHDRAW_LIMIT);
        console.log("Bank Cap:", BANK_CAP);
    }
}