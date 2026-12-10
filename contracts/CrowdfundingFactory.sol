// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./Crowdfunding.sol";

/**
 * @title CrowdfundingFactory
 * @notice Factory contract to deploy and track multiple independent Crowdfunding campaigns.
 * @dev Enables decentralized project launchpad capabilities.
 */
contract CrowdfundingFactory {
    // =============================================================
    //                           EVENTS
    // =============================================================
    event CampaignCreated(
        address indexed campaignAddress,
        address indexed creator,
        uint256 goal,
        uint64 durationSeconds,
        uint256 campaignId
    );

    // =============================================================
    //                       STORAGE VARIABLES
    // =============================================================
    /// @notice Array containing all deployed campaign addresses
    address[] public deployedCampaigns;

    /// @notice Mapping from creator address to their created campaigns
    mapping(address => address[]) public creatorCampaigns;

    /// @notice Upper bound for getCampaigns() page size.
    /// @dev Mitigates RPC-layer DoS: an unbounded `limit` would make nodes
    ///      serialize arbitrarily large arrays in a single eth_call response.
    uint256 public constant MAX_PAGE_SIZE = 100;

    // =============================================================
    //                      EXTERNAL FUNCTIONS
    // =============================================================

    /**
     * @notice Deploys a new Crowdfunding contract
     * @param _goal Target amount of wei for the campaign
     * @param _durationSeconds Duration of campaign in seconds
     * @return campaignAddress The address of the freshly deployed Crowdfunding contract
     *
     * Tạo chiến dịch Crowdfunding độc lập mới qua Factory (TV2 - phần hỏi sâu).
     *
     * Đặc trưng:
     *   - Tách biệt hoàn toàn: mỗi lần gọi tạo 1 địa chỉ, storage và số dư ETH riêng.
     *   - Ủy quyền đúng chủ sở hữu: truyền `msg.sender` vào constructor; nếu để
     *     Crowdfunding lấy mặc định `msg.sender` bên trong thì Factory sẽ bị nhầm là creator.
     */
    function createCampaign(
        uint256 _goal,
        uint64 _durationSeconds
    ) external returns (address campaignAddress) {
        // --- Bước 1: Triển khai hợp đồng con với chủ dự án là người gọi Factory ---
        Crowdfunding campaign = new Crowdfunding(
            msg.sender,                                       // bắt buộc truyền người gọi, không dùng address(this)
            _goal,
            _durationSeconds
        );

        // --- Bước 2: Lập chỉ mục kép (danh sách tổng + danh sách theo người tạo) ---
        campaignAddress = address(campaign);
        deployedCampaigns.push(campaignAddress);              // phục vụ phân trang toàn bộ chiến dịch
        creatorCampaigns[msg.sender].push(campaignAddress);   // phục vụ tra cứu nhanh theo ví người tạo

        emit CampaignCreated(
            campaignAddress,
            msg.sender,
            _goal,
            _durationSeconds,
            deployedCampaigns.length - 1                      // campaignId = chỉ số trong mảng tổng (bắt đầu từ 0)
        );
    }

    /**
     * @notice Returns total number of campaigns ever deployed
     */
    function totalCampaigns() external view returns (uint256) {
        return deployedCampaigns.length;
    }

    /**
     * @notice Returns all campaigns created by a specific address
     */
    function getCampaignsByCreator(address _creator) external view returns (address[] memory) {
        return creatorCampaigns[_creator];
    }

    /**
     * @notice Returns a batch slice of deployed campaigns for frontend pagination
     *
     * Lấy một trang danh sách chiến dịch (offset, limit) để tránh DoS tầng RPC.
     *
     * Nguyên lý:
     *   - Nếu `offset >= total` -> trả mảng rỗng thay vì revert (an toàn cho UI).
     *   - Nếu `limit > MAX_PAGE_SIZE (100)` -> tự cắt xuống tối đa 100 phần tử trong
     *     1 lần eth_call, tránh nút RPC phải tuần tự hóa mảng quá lớn.
     */
    function getCampaigns(uint256 offset, uint256 limit) external view returns (address[] memory batch) {
        uint256 total = deployedCampaigns.length;
        if (offset >= total) {
            return new address[](0);                          // ngoài biên -> trả mảng rỗng, không báo lỗi
        }

        uint256 pageSize = limit > MAX_PAGE_SIZE ? MAX_PAGE_SIZE : limit; // cắt trần tối đa 100 phần tử/trang
        uint256 end = offset + pageSize;
        if (end > total) {
            end = total;                                      // trang cuối có thể ít hơn pageSize
        }

        uint256 size = end - offset;
        batch = new address[](size);
        for (uint256 i = 0; i < size; i++) {
            batch[i] = deployedCampaigns[offset + i];
        }
    }
}
