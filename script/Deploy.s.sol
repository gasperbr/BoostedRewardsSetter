// SPDX-License-Identifier: UNLICENSED
pragma solidity =0.8.33;

import {Script} from "forge-std/Script.sol";
import {LqtyBoostedFeesSetter} from "../src/LqtyBoostedFeesSetter.sol";
import {ILqtyGovernance} from "../src/interfaces/ILqtyGovernance.sol";
import {IFlashAccountant} from "evm-contracts/src/interfaces/IFlashAccountant.sol";
import {IERC20} from "forge-std/interfaces/IERC20.sol";

contract Deploy is Script {
    address payable constant EKUBO_CORE = payable(0x00000000000014aA86C5d3c41765bb24e11bd701);
    address constant BOOST_TOKEN = 0x6440f144b7e50D6a8439336510312d2F54beB01D;
    address constant LQTY_GOVERNANCE = 0x807DEf5E7d057DF05C796F4bc75C3Fe82Bd6EeE1;

    function run() external returns (LqtyBoostedFeesSetter setter) {
        vm.startBroadcast();

        setter = new LqtyBoostedFeesSetter(
            IFlashAccountant(EKUBO_CORE), IERC20(BOOST_TOKEN), ILqtyGovernance(LQTY_GOVERNANCE)
        );

        vm.stopBroadcast();
    }
}
