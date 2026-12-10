// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./Crowdfunding.sol";

/**
 * @title CrowdfundingFactory
 * @notice Hợp đồng nhà máy dùng để khởi tạo và quản lý danh sách nhiều chiến dịch Crowdfunding độc lập.
 * @dev Mỗi chiến dịch có địa chỉ, vùng nhớ storage và số dư ETH tách biệt hoàn toàn.
 */
contract CrowdfundingFactory {
    // =============================================================
    //                         SỰ KIỆN (EVENTS)
    // =============================================================
    event CampaignCreated(
        address indexed campaignAddress,
        address indexed creator,
        uint256 goal,
        uint64 durationSeconds,
        uint256 campaignId
    );

    // =============================================================
    //                       BIẾN TRẠNG THÁI (STORAGE)
    // =============================================================
    /// @notice Mảng lưu địa chỉ toàn bộ chiến dịch đã được triển khai
    address[] public deployedCampaigns;

    /// @notice Bảng ánh xạ từ địa chỉ người tạo tới danh sách chiến dịch của người đó
    mapping(address => address[]) public creatorCampaigns;

    /// @notice Giới hạn tối đa số phần tử trả về cho mỗi trang của hàm getCampaigns().
    /// @dev Chống tấn công từ chối dịch vụ tầng RPC: nếu không giới hạn `limit`, nút mạng phải
    ///      tuần tự hóa mảng địa chỉ quá lớn trong một truy vấn eth_call duy nhất.
    uint256 public constant MAX_PAGE_SIZE = 100;

    // =============================================================
    //                       CÁC HÀM NGHIỆP VỤ
    // =============================================================

    /**
     * @notice Tạo chiến dịch Crowdfunding độc lập mới qua Factory (TV2 - phần hỏi sâu).
     * @param _goal Mục tiêu vốn của chiến dịch (tính bằng wei)
     * @param _durationSeconds Thời lượng chiến dịch (tính bằng giây)
     * @return campaignAddress Địa chỉ của hợp đồng Crowdfunding vừa triển khai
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
     * @notice Trả về tổng số chiến dịch đã từng được triển khai qua Factory.
     */
    function totalCampaigns() external view returns (uint256) {
        return deployedCampaigns.length;
    }

    /**
     * @notice Trả về toàn bộ danh sách chiến dịch do một địa chỉ cụ thể tạo ra.
     */
    function getCampaignsByCreator(address _creator) external view returns (address[] memory) {
        return creatorCampaigns[_creator];
    }

    /**
     * @notice Lấy một trang danh sách chiến dịch (offset, limit) để frontend phân trang và tránh DoS tầng RPC.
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
