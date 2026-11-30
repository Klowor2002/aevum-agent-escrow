// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title AgentEscrow
/// @notice Milestone escrow for agent work, settled in tUSD8 on QDay Aevum Testnet.
/// @dev A client locks the full job value up front. The worker proves each
/// milestone on chain (proof hash); client approval releases that milestone.
/// Expired, unapproved milestones are reclaimable by the client, so funds can
/// never lock forever. A gasless funding path uses EIP-3009
/// `receiveWithAuthorization`: the client signs once, a relayer submits, and
/// only this contract can pull the signed funds.
/// @dev Single file, no external dependencies. Solidity ^0.8.24, Shanghai EVM.

interface IERC20 {
    function transferFrom(address from, address to, uint256 value) external returns (bool);
    function transfer(address to, uint256 value) external returns (bool);
    function balanceOf(address account) external view returns (uint256);
    function allowance(address owner, address spender) external view returns (uint256);
}

/// @dev Minimal EIP-3009 subset (USDC-style) as deployed on tUSD8.
interface IERC3009 {
    function receiveWithAuthorization(
        address from,
        address to,
        uint256 value,
        uint256 validAfter,
        uint256 validBefore,
        bytes32 nonce,
        bytes calldata signature
    ) external;
}

contract AgentEscrow {
    IERC20 public immutable token;

    uint256 public nextJobId;

    enum MilestoneStatus {
        Unfunded,
        Funded,
        Delivered,
        Released,
        Reclaimed
    }

    struct Milestone {
        uint256 amount;
        uint256 deadline;
        MilestoneStatus status;
        bytes32 proofHash;
    }

    struct Job {
        address client;
        address worker;
        uint256 total;
        uint256 funded;
        bool cancelled;
        Milestone[] milestones;
    }

    mapping(uint256 => Job) private jobs;

    bool private locked;

    event JobCreated(
        uint256 indexed jobId,
        address indexed client,
        address indexed worker,
        uint256 total,
        uint256 milestoneCount
    );
    event JobFunded(uint256 indexed jobId, address indexed funder, uint256 amount);
    event DeliverySubmitted(uint256 indexed jobId, uint256 indexed milestoneId, bytes32 proofHash);
    event MilestoneReleased(
        uint256 indexed jobId, uint256 indexed milestoneId, address indexed worker, uint256 amount
    );
    event MilestoneReclaimed(
        uint256 indexed jobId, uint256 indexed milestoneId, address indexed client, uint256 amount
    );
    event JobCancelled(uint256 indexed jobId);

    error ZeroAddress();
    error NotClient();
    error NotWorker();
    error JobCancelledErr();
    error AlreadyFunded();
    error NotFunded();
    error WrongAmount();
    error BadMilestones();
    error BadMilestone();
    error BadProof();
    error NotDeliverable();
    error NotApprovable();
    error NotReclaimable();
    error TransferFailed();
    error Reentrant();

    modifier nonReentrant() {
        if (locked) revert Reentrant();
        locked = true;
        _;
        locked = false;
    }

    modifier onlyClient(uint256 jobId) {
        if (msg.sender != jobs[jobId].client) revert NotClient();
        _;
    }

    modifier onlyWorker(uint256 jobId) {
        if (msg.sender != jobs[jobId].worker) revert NotWorker();
        _;
    }

    modifier notCancelled(uint256 jobId) {
        if (jobs[jobId].cancelled) revert JobCancelledErr();
        _;
    }

    constructor(address token_) {
        if (token_ == address(0)) revert ZeroAddress();
        token = IERC20(token_);
    }

    /// @notice Create a job. The client funds the total afterwards via `fund`
    /// or gaslessly via `fundWithAuthorization`.
    /// @param worker The worker who will deliver the milestones.
    /// @param amounts tUSD8 amount per milestone (6 decimals on tUSD8).
    /// @param deadlines Unix timestamp per milestone; reclaim opens after it.
    /// @return jobId The new job id.
    function createJob(address worker, uint256[] calldata amounts, uint256[] calldata deadlines)
        external
        returns (uint256 jobId)
    {
        if (worker == address(0) || worker == msg.sender) revert ZeroAddress();
        if (amounts.length == 0 || amounts.length != deadlines.length) revert BadMilestones();

        uint256 total;
        for (uint256 i = 0; i < amounts.length; i++) {
            if (amounts[i] == 0) revert BadMilestones();
            if (deadlines[i] <= block.timestamp) revert BadMilestones();
            total += amounts[i];
        }

        jobId = nextJobId++;
        Job storage job = jobs[jobId];
        job.client = msg.sender;
        job.worker = worker;
        job.total = total;
        for (uint256 i = 0; i < amounts.length; i++) {
            job.milestones.push(
                Milestone({
                    amount: amounts[i],
                    deadline: deadlines[i],
                    status: MilestoneStatus.Unfunded,
                    proofHash: bytes32(0)
                })
            );
        }

        emit JobCreated(jobId, msg.sender, worker, total, amounts.length);
    }

    /// @notice Fund a job in full with a normal ERC-20 transferFrom.
    /// The client must have approved this contract for `total` first.
    function fund(uint256 jobId) external onlyClient(jobId) notCancelled(jobId) nonReentrant {
        Job storage job = jobs[jobId];
        if (job.funded != 0) revert AlreadyFunded();
        if (job.total == 0) revert WrongAmount();

        job.funded = job.total;
        for (uint256 i = 0; i < job.milestones.length; i++) {
            job.milestones[i].status = MilestoneStatus.Funded;
        }
        if (!token.transferFrom(msg.sender, address(this), job.total)) revert TransferFailed();

        emit JobFunded(jobId, msg.sender, job.total);
    }

    /// @notice Fund a job in full with one EIP-3009 signature. The client needs
    /// no tQDAY: a relayer submits this tx. The signed nonce is the client's
    /// choice (it is part of their signature); the binding this contract
    /// enforces is value == total and recipient == this contract, and
    /// `receiveWithAuthorization` (not `transferWithAuthorization`) means only
    /// this contract can pull the signed funds.
    function fundWithAuthorization(
        uint256 jobId,
        uint256 validAfter,
        uint256 validBefore,
        bytes32 nonce,
        bytes calldata signature
    ) external notCancelled(jobId) nonReentrant {
        Job storage job = jobs[jobId];
        if (job.funded != 0) revert AlreadyFunded();
        if (job.total == 0) revert WrongAmount();

        job.funded = job.total;
        for (uint256 i = 0; i < job.milestones.length; i++) {
            job.milestones[i].status = MilestoneStatus.Funded;
        }
        IERC3009(address(token)).receiveWithAuthorization(
            job.client, address(this), job.total, validAfter, validBefore, nonce, signature
        );

        emit JobFunded(jobId, job.client, job.total);
    }

    /// @notice Worker posts the delivery proof hash for one milestone.
    function submitDelivery(uint256 jobId, uint256 milestoneId, bytes32 proofHash)
        external
        onlyWorker(jobId)
        notCancelled(jobId)
    {
        Job storage job = jobs[jobId];
        if (milestoneId >= job.milestones.length) revert BadMilestone();
        Milestone storage m = job.milestones[milestoneId];
        if (m.status != MilestoneStatus.Funded) revert NotDeliverable();
        if (proofHash == bytes32(0)) revert BadProof();

        m.status = MilestoneStatus.Delivered;
        m.proofHash = proofHash;

        emit DeliverySubmitted(jobId, milestoneId, proofHash);
    }

    /// @notice Client approves a delivered milestone; its amount is released
    /// to the worker. Each milestone pays at most once.
    function approveMilestone(uint256 jobId, uint256 milestoneId)
        external
        onlyClient(jobId)
        notCancelled(jobId)
        nonReentrant
    {
        Job storage job = jobs[jobId];
        if (milestoneId >= job.milestones.length) revert BadMilestone();
        Milestone storage m = job.milestones[milestoneId];
        if (m.status != MilestoneStatus.Delivered) revert NotApprovable();

        m.status = MilestoneStatus.Released;
        if (!token.transfer(job.worker, m.amount)) revert TransferFailed();

        emit MilestoneReleased(jobId, milestoneId, job.worker, m.amount);
    }

    /// @notice After a milestone's deadline, with no delivery or no approval,
    /// the client reclaims that milestone's amount.
    function reclaimExpired(uint256 jobId, uint256 milestoneId)
        external
        onlyClient(jobId)
        notCancelled(jobId)
        nonReentrant
    {
        Job storage job = jobs[jobId];
        if (milestoneId >= job.milestones.length) revert BadMilestone();
        Milestone storage m = job.milestones[milestoneId];
        if (m.status != MilestoneStatus.Funded && m.status != MilestoneStatus.Delivered) {
            revert NotReclaimable();
        }
        if (block.timestamp <= m.deadline) revert NotReclaimable();

        m.status = MilestoneStatus.Reclaimed;
        if (!token.transfer(job.client, m.amount)) revert TransferFailed();

        emit MilestoneReclaimed(jobId, milestoneId, job.client, m.amount);
    }

    /// @notice Cancel an unfunded job. Funded jobs use per-milestone reclaim.
    function cancelJob(uint256 jobId) external onlyClient(jobId) notCancelled(jobId) {
        Job storage job = jobs[jobId];
        if (job.funded != 0) revert NotFunded();
        job.cancelled = true;
        emit JobCancelled(jobId);
    }

    // ---- views ----

    function getJob(uint256 jobId)
        external
        view
        returns (
            address client,
            address worker,
            uint256 total,
            uint256 funded,
            bool cancelled,
            uint256 milestoneCount
        )
    {
        Job storage job = jobs[jobId];
        return (
            job.client,
            job.worker,
            job.total,
            job.funded,
            job.cancelled,
            job.milestones.length
        );
    }

    function getMilestone(uint256 jobId, uint256 milestoneId)
        external
        view
        returns (uint256 amount, uint256 deadline, MilestoneStatus status, bytes32 proofHash)
    {
        Milestone storage m = jobs[jobId].milestones[milestoneId];
        return (m.amount, m.deadline, m.status, m.proofHash);
    }
}
