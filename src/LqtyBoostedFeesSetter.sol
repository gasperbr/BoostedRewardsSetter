// SPDX-License-Identifier: UNLICENSED
pragma solidity =0.8.33;

import {IERC20} from "forge-std/interfaces/IERC20.sol";
import {Ownable} from "solady/auth/Ownable.sol";

import {IFlashAccountant} from "evm-contracts/src/interfaces/IFlashAccountant.sol";
import {nextValidTime} from "evm-contracts/src/math/time.sol";

import {ILqtyGovernance} from "./interfaces/ILqtyGovernance.sol";
import {BaseBoostedFeesSetter} from "./BaseBoostedFeesSetter.sol";
import {WeightedTargets} from "./WeightedTargets.sol";

/// @title LQTY Boosted Fees Setter
/// @notice Integrates with LQTY governance to boost pool fees across weighted targets
contract LqtyBoostedFeesSetter is BaseBoostedFeesSetter, WeightedTargets, Ownable {
    IERC20 public immutable BOLD;
    ILqtyGovernance public immutable GOVERNANCE;
    uint256 public lastEpoch;
    uint256 public boostDuration = 2 weeks;

    constructor(IFlashAccountant core, IERC20 bold, ILqtyGovernance governance) BaseBoostedFeesSetter(core) {
        _initializeOwner(msg.sender);
        BOLD = bold;
        GOVERNANCE = governance;
        lastEpoch = governance.epoch();
    }

    /// @notice Sets the boost duration added to epoch start (owner only)
    /// @param duration The new duration
    function setBoostDuration(uint256 duration) external onlyOwner {
        boostDuration = duration;
    }

    /// @notice Adds a weighted target (owner only)
    /// @param target The target to add
    function addTarget(Target calldata target) external onlyOwner {
        _addTarget(target);
    }

    /// @notice Removes a target by index (owner only)
    /// @param index The index of the target to remove
    function removeTarget(uint256 index) external onlyOwner {
        _removeTarget(index);
    }

    /// @notice Claims BOLD rewards and distributes boosts across all targets
    /// @return totalAmount The total reward amount distributed
    /// @return startTime The start time of the boost period
    /// @return endTime The end time of the boost period
    function boostPools() external returns (uint256 totalAmount, uint64 startTime, uint64 endTime) {
        uint256 epoch = GOVERNANCE.epoch();
        if (epoch > lastEpoch) {
            GOVERNANCE.claimForInitiative(address(this));
            lastEpoch = epoch;
        }

        uint256 balance = BOLD.balanceOf(address(this));
        if (balance == 0) {
            return (0, 0, 0);
        }

        startTime = uint64(nextValidTime(block.timestamp, block.timestamp));
        endTime = uint64(nextValidTime(block.timestamp, block.timestamp + boostDuration));

        uint256 count = targetCount;
        for (uint256 i = 0; i < count; ++i) {
            Target memory target = targets[i];
            uint128 amount = _calculateWeightedAmount(target, balance);
            if (amount > 0) {
                _addBoostedFees(address(BOLD), amount, _targetToPoolKey(target), startTime, endTime);
            }
        }

        totalAmount = balance;
    }

    /// @notice Executes an arbitrary call (owner only)
    /// @param to The target address
    /// @param data The calldata
    /// @param value The ETH value to send
    function exec(address to, bytes calldata data, uint256 value) external onlyOwner {
        (bool success,) = to.call{value: value}(data);
        require(success);
    }
}
