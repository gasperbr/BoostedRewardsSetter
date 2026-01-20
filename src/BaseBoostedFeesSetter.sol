// SPDX-License-Identifier: UNLICENSED
pragma solidity =0.8.33;

import {IFlashAccountant} from "evm-contracts/src/interfaces/IFlashAccountant.sol";
import {BaseLocker} from "evm-contracts/src/base/BaseLocker.sol";
import {PoolKey} from "evm-contracts/src/types/poolKey.sol";
import {FlashAccountantLib} from "evm-contracts/src/libraries/FlashAccountantLib.sol";

/// @title Base Boosted Fees Setter
/// @notice Abstract base contract for adding boosted fees to pools
abstract contract BaseBoostedFeesSetter is BaseLocker {
    using FlashAccountantLib for IFlashAccountant;

    IFlashAccountant public immutable CORE;

    constructor(IFlashAccountant core) BaseLocker(core) {
        CORE = core;
    }

    /// @notice Adds boosted fees to a pool
    /// @param token The token being used for boosting
    /// @param amount The amount of tokens to boost with
    /// @param poolKey The pool to boost
    /// @param startTime When the boost should start
    /// @param endTime When the boost should end
    function _addBoostedFees(address token, uint128 amount, PoolKey memory poolKey, uint64 startTime, uint64 endTime)
        internal
    {
        lock(abi.encode(token, amount, poolKey, startTime, endTime));
    }

    function handleLockData(uint256, bytes memory data) internal override returns (bytes memory) {
        (address token, uint128 amount, PoolKey memory poolKey, uint64 startTime, uint64 endTime) =
            abi.decode(data, (address, uint128, PoolKey, uint64, uint64));

        uint256 realDuration = endTime - (block.timestamp > startTime ? block.timestamp : startTime);

        uint112 rate = uint112((uint256(amount) << 32) / realDuration);

        bool isToken0 = token == poolKey.token0;
        uint112 rate0 = isToken0 ? rate : 0;
        uint112 rate1 = isToken0 ? 0 : rate;

        CORE.forward(poolKey.config.extension(), abi.encode(poolKey, startTime, endTime, rate0, rate1));

        CORE.pay(token, amount);
    }
}
