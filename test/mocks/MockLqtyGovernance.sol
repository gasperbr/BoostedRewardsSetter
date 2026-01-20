// SPDX-License-Identifier: UNLICENSED
pragma solidity =0.8.33;

import {ILqtyGovernance} from "../../src/LqtyBoostedFeesSetter.sol";
import {IERC20} from "forge-std/interfaces/IERC20.sol";

contract MockLqtyGovernance is ILqtyGovernance {
    IERC20 public immutable TOKEN;
    uint256 public override epoch;
    uint256 public override epochStart;
    uint256 public claimCount;
    address public lastInitiative;

    constructor(IERC20 token) {
        TOKEN = token;
    }

    function claimForInitiative(address initiative) external override {
        claimCount++;
        lastInitiative = initiative;

        uint256 balance = TOKEN.balanceOf(address(this));
        if (balance != 0) {
            TOKEN.transfer(initiative, balance);
        }
    }

    function setEpoch(uint256 epochValue, uint256 start) external {
        epoch = epochValue;
        epochStart = start;
    }
}
