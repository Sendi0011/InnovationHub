// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ReentrancyGuard} from "openzeppelin-contracts/contracts/utils/ReentrancyGuard.sol";
//import { IERC20 } from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";
import {Ownable} from "openzeppelin-contracts/contracts/access/Ownable.sol";

/**
 * @title InnovationHub
 * @dev Platform connecting builders/founders with investors for funding or startup sales
 */
contract InnovationHub is ReentrancyGuard, Ownable {
    // Enums
    enum ProjectStatus {
        Active,
        Funded,
        Cancelled,
        Completed
    }
    enum DealType {
        Funding,
        Acquisition
    }
    enum InvestmentStatus {
        Pending,
        Accepted,
        Rejected,
        Withdrawn
    }

    // Structs
    struct Project {
        address founder;
        string name;
        string description;
        string ipfsHash; // For detailed project info, pitch deck, etc.
        DealType dealType;
        uint256 targetAmount;
        uint256 raisedAmount;
        uint256 equityPercentage; // For funding: equity offered, For acquisition: 100
        uint256 deadline;
        uint256 minimumInvestment;
        ProjectStatus status;
        uint256 createdAt;
        bool exists;
    }

    struct Investment {
        address investor;
        uint256 projectId;
        uint256 amount;
        uint256 equityShare;
        InvestmentStatus status;
        uint256 timestamp;
    }

    struct Milestone {
        string description;
        uint256 amount;
        bool completed;
        bool fundsReleased;
        uint256 votesFor;
        uint256 votesAgainst;
        mapping(address => bool) hasVoted;
    }

    // State variables
    uint256 public projectCount;
    uint256 public investmentCount;
    uint256 public platformFeePercentage = 250; // 2.5% (basis points)
    uint256 public constant BASIS_POINTS = 10000;

    mapping(uint256 => Project) public projects;
    mapping(uint256 => Investment) public investments;
    mapping(uint256 => uint256[]) public projectInvestments; // projectId => investmentIds
    mapping(uint256 => Milestone[]) public projectMilestones;
    mapping(address => uint256[]) public founderProjects;
    mapping(address => uint256[]) public investorInvestments;

    // Events
    event ProjectCreated(
        uint256 indexed projectId,
        address indexed founder,
        string name,
        DealType dealType,
        uint256 targetAmount,
        uint256 equityPercentage
    );

    event InvestmentMade(
        uint256 indexed investmentId,
        uint256 indexed projectId,
        address indexed investor,
        uint256 amount,
        uint256 equityShare
    );

    event InvestmentStatusChanged(uint256 indexed investmentId, InvestmentStatus status);

    event ProjectStatusChanged(uint256 indexed projectId, ProjectStatus status);

    event MilestoneCreated(uint256 indexed projectId, uint256 milestoneIndex, string description, uint256 amount);

    event MilestoneCompleted(uint256 indexed projectId, uint256 milestoneIndex);

    event FundsReleased(uint256 indexed projectId, uint256 milestoneIndex, uint256 amount);

    event FundsWithdrawn(uint256 indexed investmentId, address indexed investor, uint256 amount);

    constructor() Ownable(msg.sender) {}

    // Modifiers
    modifier projectExists(uint256 _projectId) {
        require(projects[_projectId].exists, "Project does not exist");
        _;
    }

    modifier onlyFounder(uint256 _projectId) {
        require(projects[_projectId].founder == msg.sender, "Not project founder");
        _;
    }

    modifier investmentExists(uint256 _investmentId) {
        require(_investmentId > 0 && _investmentId <= investmentCount, "Investment does not exist");
        _;
    }

    // Core Functions

    /**
     * @dev Create a new project
     */
    function createProject(
        string memory _name,
        string memory _description,
        string memory _ipfsHash,
        DealType _dealType,
        uint256 _targetAmount,
        uint256 _equityPercentage,
        uint256 _duration,
        uint256 _minimumInvestment
    ) external returns (uint256) {
        require(_targetAmount > 0, "Target amount must be positive");
        require(_equityPercentage > 0 && _equityPercentage <= 100, "Invalid equity percentage");
        require(_duration > 0, "Duration must be positive");

        projectCount++;
        uint256 projectId = projectCount;

        Project storage project = projects[projectId];
        project.founder = msg.sender;
        project.name = _name;
        project.description = _description;
        project.ipfsHash = _ipfsHash;
        project.dealType = _dealType;
        project.targetAmount = _targetAmount;
        project.equityPercentage = _equityPercentage;
        project.deadline = block.timestamp + _duration;
        project.minimumInvestment = _minimumInvestment;
        project.status = ProjectStatus.Active;
        project.createdAt = block.timestamp;
        project.exists = true;

        founderProjects[msg.sender].push(projectId);

        emit ProjectCreated(projectId, msg.sender, _name, _dealType, _targetAmount, _equityPercentage);

        return projectId;
    }

    /**
     * @dev Invest in a project
     */
    function invest(uint256 _projectId) external payable projectExists(_projectId) nonReentrant {
        Project storage project = projects[_projectId];

        require(project.status == ProjectStatus.Active, "Project not active");
        require(block.timestamp < project.deadline, "Project deadline passed");
        require(msg.value >= project.minimumInvestment, "Below minimum investment");
        require(msg.sender != project.founder, "Founder cannot invest");

        uint256 remainingAmount = project.targetAmount - project.raisedAmount;
        uint256 investmentAmount = msg.value > remainingAmount ? remainingAmount : msg.value;

        // Calculate equity share
        uint256 equityShare = (investmentAmount * project.equityPercentage) / project.targetAmount;

        investmentCount++;
        uint256 investmentId = investmentCount;

        Investment storage investment = investments[investmentId];
        investment.investor = msg.sender;
        investment.projectId = _projectId;
        investment.amount = investmentAmount;
        investment.equityShare = equityShare;
        investment.status = InvestmentStatus.Pending;
        investment.timestamp = block.timestamp;

        project.raisedAmount += investmentAmount;
        projectInvestments[_projectId].push(investmentId);
        investorInvestments[msg.sender].push(investmentId);

        // Refund excess
        if (msg.value > investmentAmount) {
            (bool success,) = msg.sender.call{value: msg.value - investmentAmount}("");
            require(success, "Refund failed");
        }

        emit InvestmentMade(investmentId, _projectId, msg.sender, investmentAmount, equityShare);

        // Auto-complete if target reached
        if (project.raisedAmount >= project.targetAmount) {
            project.status = ProjectStatus.Funded;
            emit ProjectStatusChanged(_projectId, ProjectStatus.Funded);
        }
    }

    /**
     * @dev Founder accepts an investment
     */
    function acceptInvestment(uint256 _investmentId) external investmentExists(_investmentId) {
        Investment storage investment = investments[_investmentId];
        Project storage project = projects[investment.projectId];

        require(project.founder == msg.sender, "Not project founder");
        require(investment.status == InvestmentStatus.Pending, "Investment not pending");

        investment.status = InvestmentStatus.Accepted;

        emit InvestmentStatusChanged(_investmentId, InvestmentStatus.Accepted);
    }

    /**
     * @dev Founder rejects an investment
     */
    function rejectInvestment(uint256 _investmentId) external investmentExists(_investmentId) nonReentrant {
        Investment storage investment = investments[_investmentId];
        Project storage project = projects[investment.projectId];

        require(project.founder == msg.sender, "Not project founder");
        require(investment.status == InvestmentStatus.Pending, "Investment not pending");

        investment.status = InvestmentStatus.Rejected;
        project.raisedAmount -= investment.amount;

        // Refund investor
        (bool success,) = investment.investor.call{value: investment.amount}("");
        require(success, "Refund failed");

        emit InvestmentStatusChanged(_investmentId, InvestmentStatus.Rejected);
    }

    /**
     * @dev Investor withdraws investment before acceptance
     */
    function withdrawInvestment(uint256 _investmentId) external investmentExists(_investmentId) nonReentrant {
        Investment storage investment = investments[_investmentId];
        Project storage project = projects[investment.projectId];

        require(investment.investor == msg.sender, "Not investor");
        require(investment.status == InvestmentStatus.Pending, "Cannot withdraw");

        investment.status = InvestmentStatus.Withdrawn;
        project.raisedAmount -= investment.amount;

        (bool success,) = msg.sender.call{value: investment.amount}("");
        require(success, "Withdrawal failed");

        emit FundsWithdrawn(_investmentId, msg.sender, investment.amount);
    }

    /**
     * @dev Create milestones for fund release
     */
    function createMilestone(uint256 _projectId, string memory _description, uint256 _amount)
        external
        onlyFounder(_projectId)
    {
        Project storage project = projects[_projectId];
        require(project.status == ProjectStatus.Funded, "Project not funded");

        Milestone storage milestone = projectMilestones[_projectId].push();
        milestone.description = _description;
        milestone.amount = _amount;
        milestone.completed = false;
        milestone.fundsReleased = false;

        emit MilestoneCreated(_projectId, projectMilestones[_projectId].length - 1, _description, _amount);
    }

    /**
     * @dev Mark milestone as completed
     */
    function completeMilestone(uint256 _projectId, uint256 _milestoneIndex) external onlyFounder(_projectId) {
        require(_milestoneIndex < projectMilestones[_projectId].length, "Invalid milestone");
        Milestone storage milestone = projectMilestones[_projectId][_milestoneIndex];
        require(!milestone.completed, "Already completed");

        milestone.completed = true;

        emit MilestoneCompleted(_projectId, _milestoneIndex);
    }

    /**
     * @dev Investors vote on milestone completion
     */
    function voteOnMilestone(uint256 _projectId, uint256 _milestoneIndex, bool _approve)
        external
        projectExists(_projectId)
    {
        require(_milestoneIndex < projectMilestones[_projectId].length, "Invalid milestone");

        // Check if msg.sender is an accepted investor for this project
        bool isInvestor = false;
        uint256[] memory investmentIds = projectInvestments[_projectId];
        for (uint256 i = 0; i < investmentIds.length; i++) {
            uint256 invId = investmentIds[i];
            Investment storage inv = investments[invId];
            if (inv.investor == msg.sender && inv.status == InvestmentStatus.Accepted) {
                isInvestor = true;
                break;
            }
        }
        require(isInvestor, "Not an investor");

        Milestone storage milestone = projectMilestones[_projectId][_milestoneIndex];
        require(milestone.completed, "Milestone not marked complete");
        require(!milestone.fundsReleased, "Funds already released");
        require(!milestone.hasVoted[msg.sender], "Already voted");

        milestone.hasVoted[msg.sender] = true;

        if (_approve) {
            milestone.votesFor++;
        } else {
            milestone.votesAgainst++;
        }
    }

    /**
     * @dev Release milestone funds after voting
     */
    function releaseMilestoneFunds(uint256 _projectId, uint256 _milestoneIndex)
        external
        nonReentrant
        projectExists(_projectId)
    {
        require(_milestoneIndex < projectMilestones[_projectId].length, "Invalid milestone");
        Project storage project = projects[_projectId];
        Milestone storage milestone = projectMilestones[_projectId][_milestoneIndex];

        require(milestone.completed, "Milestone not completed");
        require(!milestone.fundsReleased, "Funds already released");
        require(milestone.votesFor > milestone.votesAgainst, "Insufficient approval");

        milestone.fundsReleased = true;

        uint256 platformFee = (milestone.amount * platformFeePercentage) / BASIS_POINTS;
        uint256 founderAmount = milestone.amount - platformFee;

        (bool success,) = project.founder.call{value: founderAmount}("");
        require(success, "Transfer to founder failed");

        emit FundsReleased(_projectId, _milestoneIndex, founderAmount);
    }

    /**
     * @dev Cancel project and refund investors
     */
    function cancelProject(uint256 _projectId) external onlyFounder(_projectId) nonReentrant {
        Project storage project = projects[_projectId];
        require(project.status == ProjectStatus.Active, "Project not active");

        project.status = ProjectStatus.Cancelled;

        // Refund all pending investments
        uint256[] memory investmentIds = projectInvestments[_projectId];
        for (uint256 i = 0; i < investmentIds.length; i++) {
            Investment storage investment = investments[investmentIds[i]];
            if (investment.status == InvestmentStatus.Pending) {
                investment.status = InvestmentStatus.Withdrawn;
                (bool success,) = investment.investor.call{value: investment.amount}("");
                require(success, "Refund failed");
            }
        }

        emit ProjectStatusChanged(_projectId, ProjectStatus.Cancelled);
    }

    // View Functions

    function getProject(uint256 _projectId)
        external
        view
        projectExists(_projectId)
        returns (
            address founder,
            string memory name,
            string memory description,
            DealType dealType,
            uint256 targetAmount,
            uint256 raisedAmount,
            uint256 equityPercentage,
            ProjectStatus status
        )
    {
        Project storage project = projects[_projectId];
        return (
            project.founder,
            project.name,
            project.description,
            project.dealType,
            project.targetAmount,
            project.raisedAmount,
            project.equityPercentage,
            project.status
        );
    }

    function getProjectInvestments(uint256 _projectId) external view returns (uint256[] memory) {
        return projectInvestments[_projectId];
    }

    function getFounderProjects(address _founder) external view returns (uint256[] memory) {
        return founderProjects[_founder];
    }

    function getInvestorInvestments(address _investor) external view returns (uint256[] memory) {
        return investorInvestments[_investor];
    }

    function getMilestones(uint256 _projectId) external view returns (uint256) {
        return projectMilestones[_projectId].length;
    }

    // Admin Functions

    function setPlatformFee(uint256 _newFee) external onlyOwner {
        require(_newFee <= 1000, "Fee too high"); // Max 10%
        platformFeePercentage = _newFee;
    }

    function withdrawPlatformFees() external onlyOwner nonReentrant {
        uint256 balance = address(this).balance;
        (bool success,) = owner().call{value: balance}("");
        require(success, "Withdrawal failed");
    }

    receive() external payable {}
}
