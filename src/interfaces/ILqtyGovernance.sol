// SPDX-License-Identifier: UNLICENSED
pragma solidity =0.8.33;

interface ILqtyGovernance {
    function epoch() external view returns (uint256);
    function epochStart() external view returns (uint256);
    function claimForInitiative(address initiative) external;
}
