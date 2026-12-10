// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "../Crowdfunding.sol";

/**
 * @dev CÁC HỢP ĐỒNG MÔ PHỎNG TẤN CÔNG CHỈ DÙNG ĐỂ KIỂM THỬ (Hardhat suite).
 *      Tuyệt đối KHÔNG nằm trong phạm vi triển khai thực tế.
 */

/// @notice Gọi ngược lại refund() từ hàm receive() — lời gọi lồng nhau bắt buộc phải bị chặn
///         bởi khóa nonReentrant trên hàm refund().
contract ReentrancyAttacker {
    Crowdfunding public immutable campaign;

    /// @notice Dữ liệu hoàn tác (revert data) thu được từ lời gọi refund() lồng nhau —
    ///         bằng chứng khóa nonReentrant đã chặn đứng cuộc tấn công tái nhập.
    bytes public innerRevertData;

    /// @param _campaign Chiến dịch mục tiêu. Nếu gửi kèm ETH lúc khởi tạo sẽ tự động gọi pledge().
    constructor(Crowdfunding _campaign) payable {
        campaign = _campaign;
        if (msg.value > 0) {
            campaign.pledge{value: msg.value}();
        }
    }

    function attack() external {
        campaign.refund();
    }

    receive() external payable {
        // Gọi lại refund() nhưng BỌC lỗi revert bằng low-level call để giao dịch refund()
        // hợp lệ ở lớp ngoài vẫn hoàn tất được; dữ liệu revert thu lại chứng minh guard đã chặn.
        (, bytes memory data) =
            address(campaign).call(abi.encodeWithSelector(Crowdfunding.refund.selector));
        innerRevertData = data;
    }
}

/// @notice Ép chuyển ETH vào địa chỉ đích thông qua lệnh selfdestruct ngay trong constructor.
/// @dev EIP-6780 vẫn giữ cơ chế chuyển số dư sang đích ở cả hợp đồng cũ và mới; chỉ việc xóa code,
///      storage và tài khoản mới đòi hỏi tạo và hủy trong cùng giao dịch.
///      Ví dụ trong constructor này hoạt động trên cả EVM trước và sau nâng cấp Cancun.
contract ForceEther {
    constructor(address payable target) payable {
        selfdestruct(target);
    }
}

/// @notice Hợp đồng nhận tiền CHỈ DÙNG KIỂM THỬ để chứng minh cơ chế rollback TransferFailed và thử lại (retry).
/// @dev Cố tình mở quyền điều khiển để test bật/tắt nhận ETH; tuyệt đối không dùng làm ví thật.
contract RejectingReceiver {
    bool public rejectEther = true;

    function setRejectEther(bool reject) external {
        rejectEther = reject;
    }

    function pledge(Crowdfunding campaign) external payable {
        campaign.pledge{value: msg.value}();
    }

    function unpledge(Crowdfunding campaign, uint256 amount) external {
        campaign.unpledge(amount);
    }

    function claim(Crowdfunding campaign) external {
        campaign.claim();
    }

    function refund(Crowdfunding campaign) external {
        campaign.refund();
    }

    function sweep(Crowdfunding campaign) external {
        campaign.sweepExcessEther();
    }

    receive() external payable {
        require(!rejectEther, "Test receiver rejects ETH");
    }
}
