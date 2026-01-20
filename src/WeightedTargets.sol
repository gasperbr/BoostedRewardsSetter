// SPDX-License-Identifier: UNLICENSED
pragma solidity =0.8.33;

import {PoolKey, TokensMustBeSorted} from "evm-contracts/src/types/poolKey.sol";
import {PoolConfig} from "evm-contracts/src/types/poolConfig.sol";

/// @title Weighted Targets
/// @notice Abstract contract for managing weighted pool targets
/// @dev Provides functionality to set, remove, and iterate over weighted targets
abstract contract WeightedTargets {
    struct Target {
        uint96 weight;
        address token0;
        address token1;
        PoolConfig config;
    }

    uint256 public targetCount;
    uint256 public totalWeight;
    Target[] public targets;

    /// @notice Adds a target for boosting
    /// @param target The target to add
    function _addTarget(Target calldata target) internal {
        if (target.token0 >= target.token1) revert TokensMustBeSorted();
        target.config.validate();
        targets.push(
            Target({weight: target.weight, token0: target.token0, token1: target.token1, config: target.config})
        );
        totalWeight += target.weight;
        targetCount = targets.length;
    }

    /// @notice Removes a target by index using swap-and-pop
    /// @param index The index of the target to remove
    function _removeTarget(uint256 index) internal {
        uint256 lastIndex = targets.length - 1;
        uint256 removedWeight = targets[index].weight;

        if (index != lastIndex) {
            targets[index] = targets[lastIndex];
        }

        targets.pop();

        totalWeight -= removedWeight;
        targetCount = targets.length;
    }

    /// @notice Converts a Target to a PoolKey
    /// @param target The target to convert
    /// @return poolKey The resulting PoolKey
    function _targetToPoolKey(Target memory target) internal pure returns (PoolKey memory poolKey) {
        poolKey = PoolKey({token0: target.token0, token1: target.token1, config: target.config});
    }

    /// @notice Calculates the amount for a target based on its weight
    /// @param target The target
    /// @param totalAmount The total amount to distribute
    /// @return amount The proportional amount for this target
    function _calculateWeightedAmount(Target memory target, uint256 totalAmount)
        internal
        view
        returns (uint128 amount)
    {
        if (totalWeight == 0) return 0;
        amount = uint128((totalAmount * target.weight) / totalWeight);
    }
}
