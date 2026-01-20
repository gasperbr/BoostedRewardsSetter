// SPDX-License-Identifier: UNLICENSED
pragma solidity =0.8.33;

import {Test} from "forge-std/Test.sol";
import {LqtyBoostedFeesSetter} from "../src/LqtyBoostedFeesSetter.sol";
import {WeightedTargets} from "../src/WeightedTargets.sol";
import {ILqtyGovernance} from "../src/interfaces/ILqtyGovernance.sol";
import {MockLqtyGovernance} from "./mocks/MockLqtyGovernance.sol";
import {IFlashAccountant} from "evm-contracts/src/interfaces/IFlashAccountant.sol";
import {PoolConfig} from "evm-contracts/src/types/poolConfig.sol";
import {PoolKey} from "evm-contracts/src/types/poolKey.sol";
import {ICore} from "evm-contracts/src/interfaces/ICore.sol";
import {IERC20} from "forge-std/interfaces/IERC20.sol";

contract ForkTest is Test {
    address payable constant EKUBO_CORE = payable(0x00000000000014aA86C5d3c41765bb24e11bd701);
    address constant BOOST_TOKEN = 0x6440f144b7e50D6a8439336510312d2F54beB01D;
    address constant LQTY_GOVERNANCE = 0x807DEf5E7d057DF05C796F4bc75C3Fe82Bd6EeE1;

    address constant BOLD = 0x6440f144b7e50D6a8439336510312d2F54beB01D;
    address constant USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;
    PoolConfig constant BOLD_USDC_CONFIG =
        PoolConfig.wrap(0xd48eb64c9c58cb3317f44551e80acc67b9f8ccae000d1b71758e2196800000c8);

    LqtyBoostedFeesSetter setter;

    function setUp() public {
        vm.createSelectFork(vm.envString("ETH_RPC_URL"));

        setter = new LqtyBoostedFeesSetter(
            IFlashAccountant(EKUBO_CORE), IERC20(BOOST_TOKEN), ILqtyGovernance(LQTY_GOVERNANCE)
        );
    }

    function test_deployment() public view {
        assertEq(address(setter.CORE()), EKUBO_CORE);
        assertEq(address(setter.BOLD()), BOOST_TOKEN);
        assertEq(address(setter.GOVERNANCE()), LQTY_GOVERNANCE);
        assertEq(setter.owner(), address(this));
    }

    function test_governanceIntegration() public view {
        ILqtyGovernance governance = ILqtyGovernance(LQTY_GOVERNANCE);

        uint256 epoch = governance.epoch();
        uint256 epochStart = governance.epochStart();

        assertGt(epoch, 0, "Epoch should be > 0");
        assertGt(epochStart, 0, "Epoch start should be > 0");
        assertEq(setter.lastEpoch(), epoch, "Setter should track current epoch");
    }

    function test_tokenExists() public view {
        IERC20 token = IERC20(BOOST_TOKEN);

        uint256 totalSupply = token.totalSupply();
        assertGt(totalSupply, 0, "Token should have supply");
    }

    function test_boostBoldUsdcPool() public {
        // Initialize the pool first
        PoolKey memory poolKey = PoolKey({token0: BOLD, token1: USDC, config: BOLD_USDC_CONFIG});
        ICore(EKUBO_CORE).initializePool(poolKey, 0);

        // Create setter with real addresses
        LqtyBoostedFeesSetter boldSetter =
            new LqtyBoostedFeesSetter(IFlashAccountant(EKUBO_CORE), IERC20(BOLD), ILqtyGovernance(LQTY_GOVERNANCE));

        // Add BOLD/USDC pool as target
        boldSetter.addTarget(WeightedTargets.Target({weight: 1, token0: BOLD, token1: USDC, config: BOLD_USDC_CONFIG}));

        // Warp 1 week ahead (should have pending BOLD rewards)
        vm.warp(block.timestamp + 1 weeks);

        // Get epoch before boost
        uint256 epochBefore = boldSetter.lastEpoch();

        // Boost - claim from real governance and distribute
        (uint256 totalAmount,,) = boldSetter.boostPools();

        // Log results
        emit log_named_uint("Total amount boosted", totalAmount);
        emit log_named_uint("Epoch before", epochBefore);
        emit log_named_uint("Epoch after", boldSetter.lastEpoch());
    }
}
