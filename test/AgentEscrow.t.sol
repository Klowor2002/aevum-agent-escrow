// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../src/AgentEscrow.sol";

/// @notice Minimal tUSD8 stand-in: 6-decimal ERC-20 with an EIP-3009 stub.
/// The stub skips signature verification (the real tUSD8 verifies it); it
/// exists so the escrow's `fundWithAuthorization` wiring (value == total,
/// recipient == escrow, status flips) is exercised. Signature validity itself
/// is the token's job and is covered by the fork test against real tUSD8.
contract MockUSD8 {
    string public name = "tUSD8";
    string public symbol = "tUSD8";
    uint8 public decimals = 6;
    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
        totalSupply += amount;
        emit Transfer(address(0), to, amount);
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        emit Approval(msg.sender, spender, amount);
        return true;
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        require(balanceOf[msg.sender] >= amount, "insufficient");
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount;
        emit Transfer(msg.sender, to, amount);
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        require(balanceOf[from] >= amount, "insufficient");
        require(allowance[from][msg.sender] >= amount, "allowance");
        allowance[from][msg.sender] -= amount;
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        emit Transfer(from, to, amount);
        return true;
    }

    function receiveWithAuthorization(
        address from,
        address to,
        uint256 value,
        uint256,
        uint256,
        bytes32,
        bytes calldata
    ) external {
        // Stub: real tUSD8 verifies the EIP-712 signature + nonce here.
        require(balanceOf[from] >= value, "insufficient");
        balanceOf[from] -= value;
        balanceOf[to] += value;
        emit Transfer(from, to, value);
    }
}

contract AgentEscrowTest is Test {
    AgentEscrow escrow;
    MockUSD8 token;
    address client = address(0xC11E);
    address worker = address(0xBEEF);
    address stranger = address(0xDEAD);

    uint256 constant M1 = 100_000; // 0.10 tUSD8 (6 decimals)
    uint256 constant M2 = 250_000; // 0.25 tUSD8
    uint256 constant TOTAL = M1 + M2;

    function setUp() public {
        token = new MockUSD8();
        escrow = new AgentEscrow(address(token));
        token.mint(client, 10_000_000);
        vm.prank(client);
        token.approve(address(escrow), type(uint256).max);
    }

    function _createJob() internal returns (uint256 jobId) {
        uint256[] memory amounts = new uint256[](2);
        amounts[0] = M1;
        amounts[1] = M2;
        uint256[] memory deadlines = new uint256[](2);
        deadlines[0] = block.timestamp + 1 days;
        deadlines[1] = block.timestamp + 2 days;
        vm.prank(client);
        jobId = escrow.createJob(worker, amounts, deadlines);
    }

    function testCreateJob() public {
        uint256 jobId = _createJob();
        (address c, address w, uint256 total, uint256 funded, bool cancelled, uint256 n) =
            escrow.getJob(jobId);
        assertEq(c, client);
        assertEq(w, worker);
        assertEq(total, TOTAL);
        assertEq(funded, 0);
        assertFalse(cancelled);
        assertEq(n, 2);
    }

    function testCreateJobRejectsBadInput() public {
        uint256[] memory amounts = new uint256[](1);
        amounts[0] = M1;
        uint256[] memory deadlines = new uint256[](1);
        deadlines[0] = block.timestamp + 1 days;

        vm.prank(client);
        vm.expectRevert(AgentEscrow.ZeroAddress.selector);
        escrow.createJob(address(0), amounts, deadlines);

        vm.prank(client);
        vm.expectRevert(AgentEscrow.ZeroAddress.selector);
        escrow.createJob(client, amounts, deadlines);

        uint256[] memory empty = new uint256[](0);
        vm.prank(client);
        vm.expectRevert(AgentEscrow.BadMilestones.selector);
        escrow.createJob(worker, empty, empty);

        uint256[] memory zeroAmount = new uint256[](1);
        zeroAmount[0] = 0;
        vm.prank(client);
        vm.expectRevert(AgentEscrow.BadMilestones.selector);
        escrow.createJob(worker, zeroAmount, deadlines);

        uint256[] memory pastDeadline = new uint256[](1);
        pastDeadline[0] = block.timestamp;
        vm.prank(client);
        vm.expectRevert(AgentEscrow.BadMilestones.selector);
        escrow.createJob(worker, amounts, pastDeadline);
    }

    function testFullHappyPath() public {
        uint256 jobId = _createJob();
        vm.prank(client);
        escrow.fund(jobId);
        assertEq(token.balanceOf(address(escrow)), TOTAL);

        bytes32 proof = keccak256("deliverable-1");
        vm.prank(worker);
        escrow.submitDelivery(jobId, 0, proof);

        uint256 workerBefore = token.balanceOf(worker);
        vm.prank(client);
        escrow.approveMilestone(jobId, 0);
        assertEq(token.balanceOf(worker) - workerBefore, M1);

        // Milestone 1 untouched: still funded, not released.
        (, , AgentEscrow.MilestoneStatus s1, ) = escrow.getMilestone(jobId, 1);
        assertEq(uint256(s1), uint256(AgentEscrow.MilestoneStatus.Funded));
    }

    function testApproveTwiceReverts() public {
        uint256 jobId = _createJob();
        vm.prank(client);
        escrow.fund(jobId);
        vm.prank(worker);
        escrow.submitDelivery(jobId, 0, keccak256("p"));
        vm.prank(client);
        escrow.approveMilestone(jobId, 0);
        vm.prank(client);
        vm.expectRevert(AgentEscrow.NotApprovable.selector);
        escrow.approveMilestone(jobId, 0);
    }

    function testApproveWithoutDeliveryReverts() public {
        uint256 jobId = _createJob();
        vm.prank(client);
        escrow.fund(jobId);
        vm.prank(client);
        vm.expectRevert(AgentEscrow.NotApprovable.selector);
        escrow.approveMilestone(jobId, 0);
    }

    function testOnlyWorkerDelivers() public {
        uint256 jobId = _createJob();
        vm.prank(client);
        escrow.fund(jobId);
        vm.prank(stranger);
        vm.expectRevert(AgentEscrow.NotWorker.selector);
        escrow.submitDelivery(jobId, 0, keccak256("p"));
    }

    function testOnlyClientApproves() public {
        uint256 jobId = _createJob();
        vm.prank(client);
        escrow.fund(jobId);
        vm.prank(worker);
        escrow.submitDelivery(jobId, 0, keccak256("p"));
        vm.prank(stranger);
        vm.expectRevert(AgentEscrow.NotClient.selector);
        escrow.approveMilestone(jobId, 0);
    }

    function testReclaimExpired() public {
        uint256 jobId = _createJob();
        vm.prank(client);
        escrow.fund(jobId);

        // Before deadline: reclaim reverts.
        vm.prank(client);
        vm.expectRevert(AgentEscrow.NotReclaimable.selector);
        escrow.reclaimExpired(jobId, 0);

        // After deadline: reclaim returns the milestone to the client.
        vm.warp(block.timestamp + 1 days + 1);
        uint256 clientBefore = token.balanceOf(client);
        vm.prank(client);
        escrow.reclaimExpired(jobId, 0);
        assertEq(token.balanceOf(client) - clientBefore, M1);

        // Released milestone can never be reclaimed; reclaim again reverts.
        vm.prank(client);
        vm.expectRevert(AgentEscrow.NotReclaimable.selector);
        escrow.reclaimExpired(jobId, 0);
    }

    function testReclaimDeliveredButUnapproved() public {
        uint256 jobId = _createJob();
        vm.prank(client);
        escrow.fund(jobId);
        vm.prank(worker);
        escrow.submitDelivery(jobId, 1, keccak256("late-proof"));
        vm.warp(block.timestamp + 2 days + 1);
        uint256 clientBefore = token.balanceOf(client);
        vm.prank(client);
        escrow.reclaimExpired(jobId, 1);
        assertEq(token.balanceOf(client) - clientBefore, M2);
    }

    function testDoubleFundReverts() public {
        uint256 jobId = _createJob();
        vm.prank(client);
        escrow.fund(jobId);
        vm.prank(client);
        vm.expectRevert(AgentEscrow.AlreadyFunded.selector);
        escrow.fund(jobId);
    }

    function testFundWithAuthorization() public {
        uint256 jobId = _createJob();
        escrow.fundWithAuthorization(
            jobId, 0, block.timestamp + 1 hours, bytes32(uint256(1)), hex"00"
        );
        assertEq(token.balanceOf(address(escrow)), TOTAL);
        (, , AgentEscrow.MilestoneStatus s0, ) = escrow.getMilestone(jobId, 0);
        assertEq(uint256(s0), uint256(AgentEscrow.MilestoneStatus.Funded));
    }

    function testCancelUnfundedJob() public {
        uint256 jobId = _createJob();
        vm.prank(client);
        escrow.cancelJob(jobId);
        (, , , , bool cancelled, ) = escrow.getJob(jobId);
        assertTrue(cancelled);
        vm.prank(client);
        vm.expectRevert(AgentEscrow.JobCancelledErr.selector);
        escrow.fund(jobId);
    }

    function testCancelFundedJobReverts() public {
        uint256 jobId = _createJob();
        vm.prank(client);
        escrow.fund(jobId);
        vm.prank(client);
        vm.expectRevert(AgentEscrow.NotFunded.selector);
        escrow.cancelJob(jobId);
    }
}
