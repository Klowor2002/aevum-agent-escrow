// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Script.sol";
import "../src/AgentEscrow.sol";

/// @notice Deploy AgentEscrow to QDay Aevum Testnet (chain 44005).
/// @dev Usage (deployer key in a Foundry keystore, never in a file):
///   cast wallet import aevum-deployer --interactive   # test-only wallet
///   # fund aevum-deployer from the faucet (Discord /faucet, or web faucet
///   # if the address holds a little ETH/USDT/USDC on Ethereum mainnet)
///   TOKEN=0x456569838f1d43009A91ebA4263147Afd7233483 \
///     forge script script/Deploy.s.sol --rpc-url https://rpc-test.qday.info \
///     --account aevum-deployer --broadcast --legacy
contract Deploy is Script {
    function run() external {
        address token = vm.envAddress("TOKEN");
        vm.startBroadcast();
        AgentEscrow escrow = new AgentEscrow(token);
        vm.stopBroadcast();
        console.log("AgentEscrow deployed at:", address(escrow));
        console.log("token (tUSD8):", token);
    }
}
