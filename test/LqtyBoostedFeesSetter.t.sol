// SPDX-License-Identifier: UNLICENSED
pragma solidity =0.8.33;

import {Test} from "forge-std/Test.sol";
import {FullTest} from "evm-contracts/test/FullTest.sol";
import {TestToken} from "evm-contracts/test/TestToken.sol";

import {LqtyBoostedFeesSetter} from "../src/LqtyBoostedFeesSetter.sol";
import {WeightedTargets} from "../src/WeightedTargets.sol";
import {MockLqtyGovernance} from "./mocks/MockLqtyGovernance.sol";

import {BoostedFees, boostedFeesCallPoints} from "evm-contracts/src/extensions/BoostedFees.sol";
import {IBoostedFees} from "evm-contracts/src/interfaces/extensions/IBoostedFees.sol";
import {ICore} from "evm-contracts/src/interfaces/ICore.sol";
import {PoolKey} from "evm-contracts/src/types/poolKey.sol";
import {PoolId} from "evm-contracts/src/types/poolId.sol";
import {
    PoolConfig,
    createFullRangePoolConfig,
    createConcentratedPoolConfig
} from "evm-contracts/src/types/poolConfig.sol";
import {MIN_TICK, MAX_TICK} from "evm-contracts/src/math/constants.sol";
import {RouteNode, TokenAmount} from "evm-contracts/src/Router.sol";
import {SqrtRatio} from "evm-contracts/src/types/sqrtRatio.sol";
import {CallPoints} from "evm-contracts/src/types/callPoints.sol";
import {nextValidTime} from "evm-contracts/src/math/time.sol";
import {TwammPoolState} from "evm-contracts/src/types/twammPoolState.sol";
import {IERC20} from "forge-std/interfaces/IERC20.sol";
import {Ownable} from "solady/auth/Ownable.sol";

contract LqtyBoostedFeesSetterTest is FullTest {
    BoostedFees internal boostedFees;
    LqtyBoostedFeesSetter internal setter;
    MockLqtyGovernance internal governance;

    PoolKey internal poolKey1;
    PoolKey internal poolKey2;
    PoolKey internal poolKey3;

    uint256 internal positionId1;
    uint256 internal positionId2;
    uint256 internal positionId3;

    int32 internal tickLower1;
    int32 internal tickUpper1;
    int32 internal tickLower2;
    int32 internal tickUpper2;
    int32 internal tickLower3;
    int32 internal tickUpper3;

    function _deployBoostedFees() internal returns (BoostedFees deployed) {
        CallPoints memory cp = boostedFeesCallPoints(true);
        address target = address((uint160(cp.toUint8()) << 152) | 0xB005);
        deployCodeTo("BoostedFees.sol", abi.encode(core, true), target);
        deployed = BoostedFees(target);
    }

    function setUp() public override {
        super.setUp();

        uint64 currentTime = 1_000_000;
        vm.warp(currentTime);

        // Deploy BoostedFees extension
        boostedFees = _deployBoostedFees();

        // Create pools with BoostedFees extension (1% swap fee and 1% tick spacing)
        PoolConfig config1 = createConcentratedPoolConfig(uint64(184467440737095516), uint32(1), address(boostedFees));
        PoolConfig config2 = createConcentratedPoolConfig(uint64(184467440737095516), uint32(2), address(boostedFees));
        PoolConfig config3 = createConcentratedPoolConfig(uint64(184467440737095516), uint32(3), address(boostedFees));

        poolKey1 = createPool(address(token0), address(token1), 0, config1);
        poolKey2 = createPool(address(token0), address(token1), 0, config2);
        poolKey3 = createPool(address(token0), address(token1), 0, config3);

        // Add liquidity to all pools
        (positionId1, tickLower1, tickUpper1) = _addLiquidity(poolKey1, 100e18, 100e18);
        (positionId2, tickLower2, tickUpper2) = _addLiquidity(poolKey2, 100e18, 100e18);
        (positionId3, tickLower3, tickUpper3) = _addLiquidity(poolKey3, 100e18, 100e18);

        // Setup governance mock with BOLD as reward token
        governance = new MockLqtyGovernance(IERC20(address(token0)));
        governance.setEpoch(1, currentTime);

        // Deploy the setter
        setter = new LqtyBoostedFeesSetter(core, IERC20(address(token0)), governance);

        // Add weighted targets on two pools (pool2 weight=2, pool3 weight=3)
        setter.addTarget(
            WeightedTargets.Target({
                weight: 2, token0: poolKey2.token0, token1: poolKey2.token1, config: poolKey2.config
            })
        );
        setter.addTarget(
            WeightedTargets.Target({
                weight: 3, token0: poolKey3.token0, token1: poolKey3.token1, config: poolKey3.config
            })
        );
    }

    function _addLiquidity(PoolKey memory poolKey, uint256 amount0, uint256 amount1)
        internal
        returns (uint256 id, int32 tickLower, int32 tickUpper)
    {
        TestToken(poolKey.token0).approve(address(positions), amount0);
        TestToken(poolKey.token1).approve(address(positions), amount1);
        // Round ticks to be divisible by tick spacing
        int32 tickSpacing = int32(uint32(poolKey.config.concentratedTickSpacing()));
        tickLower = (MIN_TICK / tickSpacing) * tickSpacing;
        tickUpper = (MAX_TICK / tickSpacing) * tickSpacing;
        (id,,,) = positions.mintAndDeposit(poolKey, tickLower, tickUpper, uint128(amount0), uint128(amount1), 0);
    }

    function _swap(PoolKey memory poolKey, int128 amount) internal {
        token0.approve(address(router), uint256(uint128(amount)));
        router.swapAllowPartialFill(
            RouteNode({poolKey: poolKey, sqrtRatioLimit: SqrtRatio.wrap(0), skipAhead: 0}),
            TokenAmount({token: address(token0), amount: amount})
        );
    }

    function _collectFees(uint256 positionId, PoolKey memory poolKey, int32 tickLower, int32 tickUpper)
        internal
        returns (uint128 amount0, uint128 amount1)
    {
        (amount0, amount1) = positions.collectFees(positionId, poolKey, tickLower, tickUpper);
    }

    function test_boostDistributesFeesByWeight() public {
        uint64 currentTime = uint64(vm.getBlockTimestamp());

        // Fund governance with 1e18 token0 for the boost
        uint256 boostAmount = 1e18;
        token0.transfer(address(governance), boostAmount);

        // Advance to epoch 2 and trigger boost
        governance.setEpoch(2, currentTime);
        setter.boostPools();

        // Swap on all pools before boost starts (boost is scheduled for the future)
        int128 swapAmount = 1e18;
        _swap(poolKey1, swapAmount);
        _swap(poolKey2, swapAmount);
        _swap(poolKey3, swapAmount);

        // Collect fees before boost - should be roughly equal (just swap fees)
        (uint128 fees1_before,) = _collectFees(positionId1, poolKey1, tickLower1, tickUpper1);
        (uint128 fees2_before,) = _collectFees(positionId2, poolKey2, tickLower2, tickUpper2);
        (uint128 fees3_before,) = _collectFees(positionId3, poolKey3, tickLower3, tickUpper3);

        // All pools have same fee rate, so fees should be approximately equal (small rounding differences due to tick spacing)
        assertApproxEqRel(fees1_before, fees2_before, 0.01e18, "Pre-boost fees should be approx equal (pool1 vs pool2)");
        assertApproxEqRel(fees2_before, fees3_before, 0.01e18, "Pre-boost fees should be approx equal (pool2 vs pool3)");

        // Warp time to middle of boost period
        vm.warp(currentTime + 3 weeks);

        // Swap again on all pools - now boost should be active
        _swap(poolKey1, swapAmount);
        _swap(poolKey2, swapAmount);
        _swap(poolKey3, swapAmount);

        // Collect fees after boost period
        (uint128 fees1_after,) = _collectFees(positionId1, poolKey1, tickLower1, tickUpper1);
        (uint128 fees2_after,) = _collectFees(positionId2, poolKey2, tickLower2, tickUpper2);
        (uint128 fees3_after,) = _collectFees(positionId3, poolKey3, tickLower3, tickUpper3);

        // Pool1 is not boosted, so it should have similar fees to before (small rounding difference)
        assertApproxEqRel(fees1_after, fees1_before, 0.01e18, "Pool1 (unboosted) should have same fees as before");

        // Pool2 and Pool3 should have extra fees from the boost
        // Pool2 has weight 2, Pool3 has weight 3 (total weight = 5)
        // So Pool2 gets 2/5 of boost, Pool3 gets 3/5 of boost
        uint128 boost2 = fees2_after - fees2_before;
        uint128 boost3 = fees3_after - fees3_before;

        // The ratio of boost2:boost3 should be 2:3
        // Allow for some rounding error (within 1%)
        assertApproxEqRel(boost2 * 3, boost3 * 2, 0.01e18, "Boost should be proportional to weights (2:3)");

        // Verify that boosted pools actually got more fees
        assertGt(fees2_after, fees1_after, "Pool2 (boosted) should have more fees than pool1");
        assertGt(fees3_after, fees1_after, "Pool3 (boosted) should have more fees than pool1");
    }

    function test_boostWithWrongToken_reverts() public {
        uint64 currentTime = uint64(vm.getBlockTimestamp());

        // Create a third token that's not part of any pool
        TestToken thirdToken = new TestToken(address(this));

        // Create a new governance mock with the third token
        MockLqtyGovernance wrongGovernance = new MockLqtyGovernance(IERC20(address(thirdToken)));
        wrongGovernance.setEpoch(1, currentTime);

        // Create a new setter configured with the third token (which is not in the pool)
        LqtyBoostedFeesSetter wrongSetter =
            new LqtyBoostedFeesSetter(core, IERC20(address(thirdToken)), wrongGovernance);

        // Add target for pool2 (which contains token0/token1, NOT thirdToken)
        wrongSetter.addTarget(
            WeightedTargets.Target({
                weight: 1, token0: poolKey2.token0, token1: poolKey2.token1, config: poolKey2.config
            })
        );

        // Fund governance with the third token
        thirdToken.transfer(address(wrongGovernance), 1e18);

        // Advance epoch
        wrongGovernance.setEpoch(2, currentTime);

        // Trying to boost should revert because thirdToken is not in the pool
        vm.expectRevert();
        wrongSetter.boostPools();
    }

    function test_addTarget_onlyOwner() public {
        vm.prank(address(0xBEEF));
        vm.expectRevert(Ownable.Unauthorized.selector);
        setter.addTarget(
            WeightedTargets.Target({
                weight: 100, token0: poolKey1.token0, token1: poolKey1.token1, config: poolKey1.config
            })
        );
    }

    function test_boostEpoch_noTargets() public {
        uint64 currentTime = uint64(vm.getBlockTimestamp());

        // Create a fresh setter with no targets
        MockLqtyGovernance freshGovernance = new MockLqtyGovernance(IERC20(address(token0)));
        freshGovernance.setEpoch(1, currentTime);
        LqtyBoostedFeesSetter freshSetter = new LqtyBoostedFeesSetter(core, IERC20(address(token0)), freshGovernance);

        // Fund governance
        uint256 amount = 1e18;
        token0.transfer(address(freshGovernance), amount);
        freshGovernance.setEpoch(2, currentTime);

        // Should not revert, just do nothing
        freshSetter.boostPools();
        assertEq(freshGovernance.claimCount(), 1);
        assertEq(freshSetter.lastEpoch(), 2);
        // Tokens should still be in the setter since no targets
        assertEq(token0.balanceOf(address(freshSetter)), amount);
    }

    function test_removeTarget_onlyOwner() public {
        vm.prank(address(0xBEEF));
        vm.expectRevert(Ownable.Unauthorized.selector);
        setter.removeTarget(0);
    }

    function test_removeTarget_updatesWeights() public {
        // setUp already added pool2 (weight=2) and pool3 (weight=3)
        assertEq(setter.totalWeight(), 5);
        assertEq(setter.targetCount(), 2);

        // Remove first target (weight=2)
        setter.removeTarget(0);

        assertEq(setter.totalWeight(), 3);
        assertEq(setter.targetCount(), 1);

        // Remove remaining target
        setter.removeTarget(0);

        assertEq(setter.totalWeight(), 0);
        assertEq(setter.targetCount(), 0);
    }

    function test_removeTarget_swapAndPop() public {
        // Add a third target so we can test swap-and-pop behavior
        setter.addTarget(
            WeightedTargets.Target({
                weight: 7, token0: poolKey1.token0, token1: poolKey1.token1, config: poolKey1.config
            })
        );

        // Now we have: [pool2 (weight=2), pool3 (weight=3), pool1 (weight=7)]
        assertEq(setter.targetCount(), 3);
        assertEq(setter.totalWeight(), 12);

        // Get the last target's config before removal
        (, address lastToken0, address lastToken1, PoolConfig lastConfig) = setter.targets(2);

        // Remove the first target (index 0) - should swap with last
        setter.removeTarget(0);

        // Now we should have: [pool1 (weight=7), pool3 (weight=3)]
        assertEq(setter.targetCount(), 2);
        assertEq(setter.totalWeight(), 10);

        // First position should now have what was the last target
        (uint256 weight, address t0, address t1, PoolConfig config) = setter.targets(0);
        assertEq(weight, 7);
        assertEq(t0, lastToken0);
        assertEq(t1, lastToken1);
        assertEq(PoolConfig.unwrap(config), PoolConfig.unwrap(lastConfig));
    }

    function test_boostWithNoExtension_reverts() public {
        uint64 currentTime = uint64(vm.getBlockTimestamp());

        // Create a pool with no extension (address(0))
        PoolConfig noExtensionConfig = createConcentratedPoolConfig(uint64(184467440737095516), uint32(1), address(0));
        PoolKey memory noExtensionPool = createPool(address(token0), address(token1), 0, noExtensionConfig);

        // Create a fresh setter
        MockLqtyGovernance freshGovernance = new MockLqtyGovernance(IERC20(address(token0)));
        freshGovernance.setEpoch(1, currentTime);
        LqtyBoostedFeesSetter freshSetter = new LqtyBoostedFeesSetter(core, IERC20(address(token0)), freshGovernance);

        // Add the no-extension pool as a target
        freshSetter.addTarget(
            WeightedTargets.Target({
                weight: 1,
                token0: noExtensionPool.token0,
                token1: noExtensionPool.token1,
                config: noExtensionPool.config
            })
        );

        // Fund governance
        token0.transfer(address(freshGovernance), 1e18);
        freshGovernance.setEpoch(2, currentTime);

        // Trying to boost should revert because there's no extension to forward to
        vm.expectRevert();
        freshSetter.boostPools();
    }

    function test_setBoostDuration_onlyOwner() public {
        vm.prank(address(0xBEEF));
        vm.expectRevert(Ownable.Unauthorized.selector);
        setter.setBoostDuration(1 weeks);
    }

    function test_setBoostDuration_updatesValue() public {
        assertEq(setter.boostDuration(), 2 weeks);
        setter.setBoostDuration(4 weeks);
        assertEq(setter.boostDuration(), 4 weeks);
    }

    function test_boostPools_multipleCallsSameEpoch() public {
        uint64 currentTime = uint64(vm.getBlockTimestamp());

        // Fund governance with initial amount
        uint256 initialAmount = 1e18;
        token0.transfer(address(governance), initialAmount);

        // Advance to epoch 2 and trigger first boost
        governance.setEpoch(2, currentTime);
        (uint256 amount1,,) = setter.boostPools();
        assertEq(amount1, initialAmount);
        assertEq(governance.claimCount(), 1);

        // Send extra BOLD directly to setter
        uint256 extraAmount = 0.5e18;
        token0.transfer(address(setter), extraAmount);

        // Call boostPools again in same epoch - should NOT claim again but should spend extra BOLD
        (uint256 amount2,,) = setter.boostPools();
        assertEq(amount2, extraAmount);
        assertEq(governance.claimCount(), 1); // Still 1, no new claim

        // Setter should now have 0 balance
        assertEq(token0.balanceOf(address(setter)), 0);
    }

    function test_boostPools_claimsOnNewEpoch() public {
        uint64 currentTime = uint64(vm.getBlockTimestamp());

        // Fund governance
        token0.transfer(address(governance), 1e18);

        // Advance to epoch 2 and boost
        governance.setEpoch(2, currentTime);
        setter.boostPools();
        assertEq(governance.claimCount(), 1);
        assertEq(setter.lastEpoch(), 2);

        // Fund governance again for next epoch
        token0.transfer(address(governance), 1e18);

        // Advance to epoch 3 and boost again
        governance.setEpoch(3, currentTime + 1 weeks);
        setter.boostPools();
        assertEq(governance.claimCount(), 2); // Should have claimed again
        assertEq(setter.lastEpoch(), 3);
    }

    function test_boostPools_noBalanceReturnsZero() public {
        uint64 currentTime = uint64(vm.getBlockTimestamp());

        // Advance epoch but don't fund governance
        governance.setEpoch(2, currentTime);
        (uint256 amount, uint64 startTime, uint64 endTime) = setter.boostPools();

        assertEq(amount, 0);
        assertEq(startTime, 0);
        assertEq(endTime, 0);
        assertEq(governance.claimCount(), 1); // Still claimed
        assertEq(setter.lastEpoch(), 2); // Epoch updated
    }
}
