// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Script} from "forge-std/Script.sol";
import {YuzuRegistry} from "../../src/YuzuRegistry.sol";
import {SepoliaRewardDripper} from "./SepoliaMocks.sol";

/// @notice Run at least 48 hours after DeployYuzu98Sepolia (and before the registry's expiry window ends): executes the
///         queued SET_CLAIM_RELAY so vaults can claim from the mock dripper. Needs the registry admin key (the deployer).
///         forge script script/sepolia/FinalizeClaimRelaySepolia.s.sol --rpc-url https://rpc-gel-sepolia.inkonchain.com --broadcast
contract FinalizeClaimRelaySepolia is Script {
    function run() external {
        string memory j = vm.readFile("deployments/ink-sepolia.json");
        address registry = vm.parseJsonAddress(j, ".core.YuzuRegistry");
        address dripper = vm.parseJsonAddress(j, ".mocks.dripper");
        uint256 pk = vm.envUint("PRIVATE_KEY");
        vm.startBroadcast(pk);
        YuzuRegistry(registry).setClaimRelay(dripper, SepoliaRewardDripper.claimRewards.selector, true);
        vm.stopBroadcast();
    }
}
