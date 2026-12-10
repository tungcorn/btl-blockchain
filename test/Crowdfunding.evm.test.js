const { expect } = require("chai");                                  // thư viện khẳng định đúng/sai (assertion)
const { ethers } = require("hardhat");                                // thư viện Ethers.js kết nối với Hardhat EVM
const helpers = require("@nomicfoundation/hardhat-network-helpers");  // công cụ tua thời gian & mine block giả lập

const ONE = ethers.parseEther("1");                                   // hằng số 1 ETH = 10^18 wei
const DAY = 86400n;                                                   // hằng số 1 ngày = 86.400 giây (kiểu BigInt)

// PRNG có hạt (mulberry32) — fuzz deterministic, chạy lại được đúng kịch bản
function mulberry32(seed) {
  return function () {
    seed |= 0; seed = (seed + 0x6D2B79F5) | 0;
    let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

// Hàm tiện ích (TV2): triển khai nhanh 1 chiến dịch Crowdfunding mới trước mỗi ca test
async function deployCampaign(goalEth = "10", durationSec = 7n * DAY) {
  const [creator, alice, bob, charlie, hacker] = await ethers.getSigners(); // lấy 5 ví test mở khóa sẵn trên Hardhat
  const Factory = await ethers.getContractFactory("Crowdfunding");          // nạp bytecode + ABI của Crowdfunding.sol
  const campaign = await Factory.deploy(
    creator.address,                                                        // mặc định ví đầu tiên là chủ dự án
    ethers.parseEther(goalEth),                                             // đổi mục tiêu ETH sang đơn vị wei
    durationSec                                                             // thời lượng chiến dịch (giây)
  );
  await campaign.waitForDeployment();                                       // chờ block xác nhận deploy xong
  return { campaign, creator, alice, bob, charlie, hacker };
}

describe("Crowdfunding.sol — Layer 2 (EVM thật trên Hardhat Network)", function () {

  // ============================================================
  // 1. KHỞI TẠO & VALIDATION CONSTRUCTOR — [TV2: Ngô Quang Tùng]
  //    Kiểm chứng: tham số đầu vào (goal > 0, 1s..365d) và quy tắc
  //    creator = msg.sender khi truyền địa chỉ 0.
  // ============================================================
  describe("1. Khởi tạo & Validation constructor", function () {
    it("Khởi tạo đúng creator/goal/endAt, trạng thái Active, timeLeft đúng", async function () {
      const { campaign, creator } = await deployCampaign("10", 7n * DAY);
      expect(await campaign.creator()).to.equal(creator.address);           // đúng địa chỉ chủ dự án
      expect(await campaign.goal()).to.equal(ethers.parseEther("10"));      // đúng mục tiêu 10 ETH (wei)
      expect((await campaign.endAt()) - (await campaign.startAt())).to.equal(7n * DAY); // đúng thời lượng 7 ngày
      expect(await campaign.state()).to.equal(0n);                          // 0 = Active (đang mở)
      expect(await campaign.timeLeft()).to.be.greaterThan(6n * DAY);        // vừa tạo nên thời gian còn > 6 ngày
    });

    it("Revert GoalCannotBeZero khi goal = 0", async function () {
      const Factory = await ethers.getContractFactory("Crowdfunding");
      await expect(Factory.deploy(ethers.ZeroAddress, 0n, DAY))
        .to.be.revertedWithCustomError(Factory, "GoalCannotBeZero");        // chặn mục tiêu bằng 0 ngay lúc deploy
    });

    it("Revert InvalidDuration khi duration = 0", async function () {
      const Factory = await ethers.getContractFactory("Crowdfunding");
      await expect(Factory.deploy(ethers.ZeroAddress, ONE, 0n))
        .to.be.revertedWithCustomError(Factory, "InvalidDuration");         // chặn thời lượng = 0 giây
    });

    it("Revert InvalidDuration khi duration > 365 days", async function () {
      const Factory = await ethers.getContractFactory("Crowdfunding");
      await expect(Factory.deploy(ethers.ZeroAddress, ONE, 365n * DAY + 1n)) // vượt 365 ngày đúng 1 giây cũng bị chặn
        .to.be.revertedWithCustomError(Factory, "InvalidDuration");
    });

    it("creator mặc định = msg.sender khi truyền địa chỉ 0", async function () {
      const [, alice] = await ethers.getSigners();                          // bỏ qua ví 0, lấy ví thứ 2 (alice)
      const Factory = await ethers.getContractFactory("Crowdfunding");
      const c = await Factory.connect(alice).deploy(ethers.ZeroAddress, ONE, DAY); // _creator = address(0) -> tự lấy alice
      await c.waitForDeployment();
      expect(await c.creator()).to.equal(alice.address);                    // xác nhận creator đúng là alice
    });
  });

  // ============================================================
  // 2. GÓP VỐN / RÚT SỚM / HÀM NHẬN ETH TRỰC TIẾP (receive)
  // ============================================================
  describe("2. Pledge / Unpledge / receive() fallback", function () {
    it("Nhiều backer góp: tracked đúng pledgedAmount & contributorCount", async function () {
      const { campaign, alice, bob } = await deployCampaign("10", 7n * DAY);
      await campaign.connect(alice).pledge({ value: ethers.parseEther("2") });
      await campaign.connect(bob).pledge({ value: ethers.parseEther("3") });
      expect(await campaign.pledged()).to.equal(ethers.parseEther("5"));
      expect(await campaign.pledgedAmount(alice.address)).to.equal(ethers.parseEther("2"));
      expect(await campaign.pledgedAmount(bob.address)).to.equal(ethers.parseEther("3"));
      expect(await campaign.contributorCount()).to.equal(2n);
    });

    it("Revert ZeroPledge khi gọi pledge() với 0 ETH", async function () {
      const { campaign, alice } = await deployCampaign("10", 7n * DAY);
      await expect(campaign.connect(alice).pledge({ value: 0n }))
        .to.be.revertedWithCustomError(campaign, "ZeroPledge");
    });

    it("receive(): chuyển ETH trực tiếp vào contract tự động pledge", async function () {
      const { campaign, alice } = await deployCampaign("10", 7n * DAY);
      await alice.sendTransaction({
        to: await campaign.getAddress(),
        value: ethers.parseEther("1")
      });
      expect(await campaign.pledged()).to.equal(ONE);
      expect(await campaign.pledgedAmount(alice.address)).to.equal(ONE);
      expect(await campaign.contributorCount()).to.equal(1n);
    });

    it("receive(): revert ZeroPledge khi chuyển 0 ETH trực tiếp", async function () {
      const { campaign, alice } = await deployCampaign("10", 7n * DAY);
      await expect(
        alice.sendTransaction({ to: await campaign.getAddress(), value: 0n })
      ).to.be.revertedWithCustomError(campaign, "ZeroPledge");
    });

    it("Unpledge một phần: contributorCount giữ nguyên", async function () {
      const { campaign, alice } = await deployCampaign("10", 7n * DAY);
      await campaign.connect(alice).pledge({ value: ethers.parseEther("3") });
      await campaign.connect(alice).unpledge(ethers.parseEther("1"));
      expect(await campaign.pledged()).to.equal(ethers.parseEther("2"));
      expect(await campaign.pledgedAmount(alice.address)).to.equal(ethers.parseEther("2"));
      expect(await campaign.contributorCount()).to.equal(1n);
    });

    it("TV1: rút toàn bộ rồi góp lại cập nhật contributorCount đúng", async function () {
      const { campaign, alice } = await deployCampaign();
      await campaign.connect(alice).pledge({ value: ONE });
      await expect(campaign.connect(alice).unpledge(ONE))
        .to.emit(campaign, "Unpledge").withArgs(alice.address, ONE, 0n);
      expect(await campaign.pledged()).to.equal(0n);
      expect(await campaign.pledgedAmount(alice.address)).to.equal(0n);
      expect(await campaign.contributorCount()).to.equal(0n);
      expect(await ethers.provider.getBalance(await campaign.getAddress())).to.equal(0n);

      await campaign.connect(alice).pledge({ value: ONE });
      expect(await campaign.pledged()).to.equal(ONE);
      expect(await campaign.pledgedAmount(alice.address)).to.equal(ONE);
      expect(await campaign.contributorCount()).to.equal(1n);
    });

    it("TV1: unpledge tại đúng endAt bị chặn, sổ sách giữ nguyên", async function () {
      const { campaign, alice } = await deployCampaign();
      await campaign.connect(alice).pledge({ value: ONE });
      await helpers.time.setNextBlockTimestamp(await campaign.endAt());
      await expect(campaign.connect(alice).unpledge(ONE))
        .to.be.revertedWithCustomError(campaign, "CampaignEnded");
      expect(await campaign.pledged()).to.equal(ONE);
      expect(await campaign.pledgedAmount(alice.address)).to.equal(ONE);
      expect(await campaign.contributorCount()).to.equal(1n);
      expect(await ethers.provider.getBalance(await campaign.getAddress())).to.equal(ONE);
    });

    it("Unpledge quá số dư → revert NothingToRefund", async function () {
      const { campaign, alice } = await deployCampaign("10", 7n * DAY);
      await campaign.connect(alice).pledge({ value: ethers.parseEther("1") });
      await expect(campaign.connect(alice).unpledge(ethers.parseEther("2")))
        .to.be.revertedWithCustomError(campaign, "NothingToRefund");
    });

    it("Unpledge sau khi hết hạn → revert CampaignEnded", async function () {
      const { campaign, alice } = await deployCampaign("10", 2n * DAY);
      await campaign.connect(alice).pledge({ value: ONE });
      await helpers.time.setNextBlockTimestamp((await campaign.endAt()) + 1n);
      await expect(campaign.connect(alice).unpledge(ONE))
        .to.be.revertedWithCustomError(campaign, "CampaignEnded");
    });
  });

  // ============================================================
  // 3. VÒNG ĐỜI THÀNH CÔNG (claim) — [Phần chính TV2: Ngô Quang Tùng]
  //    Luận điểm: Đủ goal CHƯA đủ để giải ngân; phải qua 4 điều kiện:
  //    (1) hết hạn, (2) đủ goal, (3) đúng creator, (4) chưa claim.
  // ============================================================
  describe("3. Vòng đời THÀNH CÔNG (claim)", function () {
    it("state → Successful khi hết hạn & đạt goal; → Claimed sau khi rút", async function () {
      const { campaign, creator, alice } = await deployCampaign("10", DAY);
      await campaign.connect(alice).pledge({ value: ethers.parseEther("10") }); // alice góp đủ 10/10 ETH
      await helpers.time.increaseTo((await campaign.endAt()) + 1n); // tua qua hạn & mine 1 block để eth_call (view) thấy timestamp mới
      expect(await campaign.state()).to.equal(1n);                   // 1 = Successful
      await campaign.connect(creator).claim();                       // chủ dự án giải ngân
      expect(await campaign.state()).to.equal(3n);                   // 3 = Claimed
      expect(await campaign.claimed()).to.equal(true);               // cờ đã rút chuyển thành true
      expect(await ethers.provider.getBalance(await campaign.getAddress())).to.equal(0n); // quỹ trong contract về 0 ETH
    });

    it("TV2: đủ goal nhưng claim tại endAt - 1 vẫn revert CampaignActive", async function () {
      /* Test tiêu biểu 1 (TV2):
       *   Trước : đã góp đủ 1/1 ETH tại thời điểm trước hạn đúng 1 giây (endAt - 1).
       *   Thao tác: creator gọi claim().
       *   Sau   : bị chặn CampaignActive(); state giữ Active (0), claimed = false, tiền giữ nguyên.
       */
      const { campaign, creator, alice } = await deployCampaign("1", DAY);
      await campaign.connect(alice).pledge({ value: ONE });          // góp đủ 100% mục tiêu
      await helpers.time.setNextBlockTimestamp((await campaign.endAt()) - 1n); // đặt timestamp khối kế tiếp trước hạn 1s
      await expect(campaign.connect(creator).claim())
        .to.be.revertedWithCustomError(campaign, "CampaignActive");  // chưa hết hạn -> bị chặn ngay
      expect(await campaign.state()).to.equal(0n);                   // vẫn Active (0) để backer còn quyền unpledge
      expect(await campaign.timeLeft()).to.equal(1n);                // còn đúng 1 giây
      expect(await campaign.claimed()).to.equal(false);              // cờ claimed không đổi
      expect(await campaign.pledged()).to.equal(ONE);                // sổ sách giữ nguyên 1 ETH
      expect(await ethers.provider.getBalance(await campaign.getAddress())).to.equal(ONE); // tiền còn nguyên trong quỹ
    });

    it("Claim hai lần → revert AlreadyClaimed", async function () {
      const { campaign, creator, alice } = await deployCampaign("1", DAY);
      await campaign.connect(alice).pledge({ value: ONE });
      await helpers.time.increaseTo((await campaign.endAt()) + 1n);
      await campaign.connect(creator).claim();                       // lần 1: hợp lệ, đặt claimed = true
      await expect(campaign.connect(creator).claim())
        .to.be.revertedWithCustomError(campaign, "AlreadyClaimed");  // lần 2: bị chặn ngay dù hết hạn & đủ goal
    });

    it("Người lạ claim → revert Unauthorized", async function () {
      /* Test tiêu biểu 2 (TV2):
       *   Chiến dịch đã hết hạn & vượt mục tiêu (11/10 ETH), nhưng ví gọi là hacker (!= creator).
       *   Modifier onlyCreator chặn ngay từ đầu bằng lỗi Unauthorized().
       */
      const { campaign, alice, hacker } = await deployCampaign("10", DAY);
      await campaign.connect(alice).pledge({ value: ethers.parseEther("11") });
      await helpers.time.setNextBlockTimestamp((await campaign.endAt()) + 1n); // đặt sau hạn 1s
      await expect(campaign.connect(hacker).claim())
        .to.be.revertedWithCustomError(campaign, "Unauthorized");    // onlyCreator chặn mọi ví khác creator
    });

    it("Oversubscribed: claim nhận CẢ balance (11 ETH) dù goal 10 ETH", async function () {
      // Hỏi sâu (TV2): claim() chuyển toàn bộ address(this).balance (11 ETH), không cắt lại ở mức goal (10 ETH)
      const { campaign, creator, alice } = await deployCampaign("10", DAY);
      await campaign.connect(alice).pledge({ value: ethers.parseEther("11") }); // góp vượt mục tiêu (11 > 10)
      await helpers.time.setNextBlockTimestamp((await campaign.endAt()) + 1n);
      await expect(campaign.connect(creator).claim())
        .to.emit(campaign, "Claim")
        .withArgs(creator.address, ethers.parseEther("11"));         // sự kiện ghi nhận rút đủ 11 ETH
      expect(await ethers.provider.getBalance(await campaign.getAddress())).to.equal(0n); // không để kẹt 1 ETH dư
    });

    it("Refund khi đã SUCCESSFUL → revert GoalAlreadyReached", async function () {
      const { campaign, alice } = await deployCampaign("10", DAY);
      await campaign.connect(alice).pledge({ value: ethers.parseEther("11") });
      await helpers.time.setNextBlockTimestamp((await campaign.endAt()) + 1n);
      await expect(campaign.connect(alice).refund())
        .to.be.revertedWithCustomError(campaign, "GoalAlreadyReached"); // đủ mục tiêu thì không được đòi hoàn tiền
    });

    it("Biên thời gian: claim hợp lệ TẠI ĐÚNG giây endAt (ts == endAt)", async function () {
      /* Test tiêu biểu 3 (TV2):
       *   Kiểm tra ranh giới đóng/mở: tại ts == endAt, điều kiện `block.timestamp < endAt`
       *   trở thành sai -> unpledge đã đóng, đồng thời claim() mở và rút thành công.
       */
      const { campaign, creator, alice } = await deployCampaign("1", DAY);
      await campaign.connect(alice).pledge({ value: ONE });
      await helpers.time.setNextBlockTimestamp(await campaign.endAt()); // đúng mốc ts == endAt
      await expect(campaign.connect(creator).claim())
        .to.emit(campaign, "Claim")
        .withArgs(creator.address, ONE);                             // rút thành công ngay tại giây endAt
    });
  });

  // ============================================================
  // 4. VÒNG ĐỜI THẤT BẠI & HOÀN TIỀN (refund)
  // ============================================================
  describe("4. Vòng đời THẤT BẠI & refund", function () {
    it("state → Failed khi hết hạn & không đạt goal; claim → GoalNotReached", async function () {
      const { campaign, creator, alice } = await deployCampaign("10", DAY);
      await campaign.connect(alice).pledge({ value: ethers.parseEther("3") });
      await helpers.time.increaseTo((await campaign.endAt()) + 1n);
      expect(await campaign.state()).to.equal(2n); // Failed
      await expect(campaign.connect(creator).claim())
        .to.be.revertedWithCustomError(campaign, "GoalNotReached");
    });

    it("Refund khi CÒN HẠN → revert CampaignActive", async function () {
      const { campaign, alice } = await deployCampaign("10", DAY);
      await campaign.connect(alice).pledge({ value: ethers.parseEther("3") });
      await expect(campaign.connect(alice).refund())
        .to.be.revertedWithCustomError(campaign, "CampaignActive");
    });

    it("Refund đúng 100% số tiền; pledged giảm tương ứng (bất biến)", async function () {
      const { campaign, alice } = await deployCampaign("10", DAY);
      await campaign.connect(alice).pledge({ value: ethers.parseEther("3") });
      await helpers.time.setNextBlockTimestamp((await campaign.endAt()) + 1n);
      await expect(campaign.connect(alice).refund())
        .to.emit(campaign, "Refund")
        .withArgs(alice.address, ethers.parseEther("3"));
      expect(await campaign.pledged()).to.equal(0n);
      expect(await campaign.pledgedAmount(alice.address)).to.equal(0n);
      expect(await ethers.provider.getBalance(await campaign.getAddress())).to.equal(0n);
    });

    it("Refund hai lần → revert NothingToRefund", async function () {
      const { campaign, alice } = await deployCampaign("10", DAY);
      await campaign.connect(alice).pledge({ value: ethers.parseEther("3") });
      await helpers.time.setNextBlockTimestamp((await campaign.endAt()) + 1n);
      await campaign.connect(alice).refund();
      await expect(campaign.connect(alice).refund())
        .to.be.revertedWithCustomError(campaign, "NothingToRefund");
    });

    it("Biên thời gian: TẠI ĐÚNG giây endAt, pledge bị chặn ngay lập tức", async function () {
      const { campaign, alice } = await deployCampaign("10", DAY);
      await helpers.time.setNextBlockTimestamp(await campaign.endAt());
      await expect(campaign.connect(alice).pledge({ value: ONE }))
        .to.be.revertedWithCustomError(campaign, "CampaignEnded");
      expect(await campaign.state()).to.equal(2n); // Failed (chưa goal)
    });

    it("Đạt goal ĐÚNG từng wei (pledged == goal) → Successful", async function () {
      const { campaign, alice } = await deployCampaign("10", DAY);
      await campaign.connect(alice).pledge({ value: ethers.parseEther("10") });
      await helpers.time.increaseTo(await campaign.endAt());
      expect(await campaign.state()).to.equal(1n); // Successful (dùng >=)
    });
  });

  // ============================================================
  // 5. BẢO MẬT: REENTRANCY / FORCED-ETH / SWEEP
  // ============================================================
  describe("5. Bảo mật: Reentrancy / Forced-ETH / sweepExcessEther", function () {
    async function deployRejectingReceiver() {
      const Receiver = await ethers.getContractFactory("RejectingReceiver");
      const receiver = await Receiver.deploy();
      await receiver.waitForDeployment();
      return receiver;
    }

    it("TV3: refund lỗi rollback; backer khác vẫn rút được; retry thành công", async function () {
      const { campaign, alice } = await deployCampaign("10", DAY);
      const receiver = await deployRejectingReceiver();
      const receiverAddress = await receiver.getAddress();
      const campaignAddress = await campaign.getAddress();
      await receiver.pledge(campaignAddress, { value: ONE });
      await campaign.connect(alice).pledge({ value: 2n * ONE });
      await helpers.time.increaseTo(await campaign.endAt());

      await expect(receiver.refund(campaignAddress))
        .to.be.revertedWithCustomError(campaign, "TransferFailed");
      expect(await campaign.pledgedAmount(receiverAddress)).to.equal(ONE);
      expect(await campaign.pledged()).to.equal(3n * ONE);
      expect(await ethers.provider.getBalance(campaignAddress)).to.equal(3n * ONE);
      expect(await ethers.provider.getBalance(receiverAddress)).to.equal(0n);

      await expect(campaign.connect(alice).refund())
        .to.emit(campaign, "Refund").withArgs(alice.address, 2n * ONE);
      expect(await campaign.pledgedAmount(alice.address)).to.equal(0n);
      expect(await campaign.pledgedAmount(receiverAddress)).to.equal(ONE);
      expect(await campaign.pledged()).to.equal(ONE);
      expect(await ethers.provider.getBalance(campaignAddress)).to.equal(ONE);

      await receiver.setRejectEther(false);
      await expect(receiver.refund(campaignAddress))
        .to.emit(campaign, "Refund").withArgs(receiverAddress, ONE);
      expect(await campaign.pledgedAmount(receiverAddress)).to.equal(0n);
      expect(await campaign.pledged()).to.equal(0n);
      expect(await ethers.provider.getBalance(campaignAddress)).to.equal(0n);
      expect(await ethers.provider.getBalance(receiverAddress)).to.equal(ONE);
    });

    it("TV1: unpledge lỗi rollback sổ sách/bộ đếm và có thể retry", async function () {
      const { campaign } = await deployCampaign();
      const receiver = await deployRejectingReceiver();
      const receiverAddress = await receiver.getAddress();
      const campaignAddress = await campaign.getAddress();
      await receiver.pledge(campaignAddress, { value: ONE });
      await expect(receiver.unpledge(campaignAddress, ONE))
        .to.be.revertedWithCustomError(campaign, "TransferFailed");
      expect(await campaign.pledged()).to.equal(ONE);
      expect(await campaign.pledgedAmount(receiverAddress)).to.equal(ONE);
      expect(await campaign.contributorCount()).to.equal(1n);
      expect(await ethers.provider.getBalance(campaignAddress)).to.equal(ONE);
      expect(await ethers.provider.getBalance(receiverAddress)).to.equal(0n);

      await receiver.setRejectEther(false);
      await receiver.unpledge(campaignAddress, ONE);
      expect(await campaign.pledged()).to.equal(0n);
      expect(await campaign.pledgedAmount(receiverAddress)).to.equal(0n);
      expect(await campaign.contributorCount()).to.equal(0n);
      expect(await ethers.provider.getBalance(campaignAddress)).to.equal(0n);
      expect(await ethers.provider.getBalance(receiverAddress)).to.equal(ONE);
    });

    it("TV2: claim lỗi rollback claimed, giữ quỹ và có thể retry", async function () {
      /* Hỏi sâu (TV2): Mô phỏng creator là 1 hợp đồng từ chối nhận ETH (RejectingReceiver).
       *   - Giai đoạn 1 (lỗi): `.call` thất bại -> revert TransferFailed(), EVM rollback `claimed` về false.
       *   - Giai đoạn 2 (sửa & retry): bật nhận ETH lại -> gọi claim() lần nữa rút thành công 1 ETH.
       */
      const [, alice] = await ethers.getSigners();
      const receiver = await deployRejectingReceiver();              // mặc định receiver.rejectEther = true (chặn nhận ETH)
      const receiverAddress = await receiver.getAddress();
      const Campaign = await ethers.getContractFactory("Crowdfunding");
      const campaign = await Campaign.deploy(receiverAddress, ONE, DAY); // đặt chính RejectingReceiver làm creator
      await campaign.waitForDeployment();
      const campaignAddress = await campaign.getAddress();
      await campaign.connect(alice).pledge({ value: ONE });          // alice góp đủ 1 ETH
      await helpers.time.increaseTo(await campaign.endAt());         // tua tới đúng hạn & mine block

      // --- Giai đoạn 1: Receiver đang chặn ETH -> claim() revert và rollback toàn bộ ---
      await expect(receiver.claim(campaignAddress))
        .to.be.revertedWithCustomError(campaign, "TransferFailed");  // .call trả false -> revert TransferFailed()
      expect(await campaign.claimed()).to.equal(false);              // claimed được EVM rollback về false
      expect(await campaign.state()).to.equal(1n);                   // vẫn là Successful (1) để creator retry
      expect(await campaign.pledged()).to.equal(ONE);
      expect(await campaign.pledgedAmount(alice.address)).to.equal(ONE);
      expect(await ethers.provider.getBalance(campaignAddress)).to.equal(ONE); // quỹ vẫn an toàn trong contract
      expect(await ethers.provider.getBalance(receiverAddress)).to.equal(0n);

      // --- Giai đoạn 2: Receiver mở nhận ETH -> gọi lại claim() thành công ---
      await receiver.setRejectEther(false);                          // bật lại cho phép receiver nhận ETH
      await expect(receiver.claim(campaignAddress))
        .to.emit(campaign, "Claim").withArgs(receiverAddress, ONE);  // gọi lại thành công và phát sự kiện Claim
      expect(await campaign.claimed()).to.equal(true);
      expect(await campaign.state()).to.equal(3n);                   // 3 = Claimed
      expect(await campaign.pledged()).to.equal(ONE);                // sổ sách lịch sử giữ nguyên sau claim
      expect(await ethers.provider.getBalance(campaignAddress)).to.equal(0n);
      expect(await ethers.provider.getBalance(receiverAddress)).to.equal(ONE); // receiver đã nhận đủ 1 ETH
    });

    it("TV3: sweep lỗi giữ phần dư và khoản góp; retry chỉ lấy phần dư", async function () {
      const [, alice] = await ethers.getSigners();
      const receiver = await deployRejectingReceiver();
      const receiverAddress = await receiver.getAddress();
      const Campaign = await ethers.getContractFactory("Crowdfunding");
      const campaign = await Campaign.deploy(receiverAddress, 10n * ONE, DAY);
      await campaign.waitForDeployment();
      const campaignAddress = await campaign.getAddress();
      const excess = ethers.parseEther("0.7");
      await campaign.connect(alice).pledge({ value: ONE });
      const ForceEther = await ethers.getContractFactory("ForceEther");
      const force = await ForceEther.deploy(campaignAddress, { value: excess });
      await force.waitForDeployment();

      await expect(receiver.sweep(campaignAddress))
        .to.be.revertedWithCustomError(campaign, "TransferFailed");
      expect(await campaign.pledged()).to.equal(ONE);
      expect(await campaign.pledgedAmount(alice.address)).to.equal(ONE);
      expect(await ethers.provider.getBalance(campaignAddress)).to.equal(ONE + excess);
      expect(await ethers.provider.getBalance(receiverAddress)).to.equal(0n);

      await receiver.setRejectEther(false);
      await expect(receiver.sweep(campaignAddress))
        .to.emit(campaign, "Sweep").withArgs(receiverAddress, excess);
      expect(await campaign.state()).to.equal(0n); // sweep không cần chờ hết hạn
      expect(await campaign.pledged()).to.equal(ONE);
      expect(await campaign.pledgedAmount(alice.address)).to.equal(ONE);
      expect(await ethers.provider.getBalance(campaignAddress)).to.equal(ONE);
      expect(await ethers.provider.getBalance(receiverAddress)).to.equal(excess);
    });

    it("ReentrancyAttacker: guard chặn nested refund, refund hợp lệ vẫn hoàn tất", async function () {
      const { campaign } = await deployCampaign("10", DAY);
      const Attacker = await ethers.getContractFactory("ReentrancyAttacker");
      const attacker = await Attacker.deploy(await campaign.getAddress(), { value: ONE });
      await attacker.waitForDeployment();
      const attackerAddress = await attacker.getAddress();
      const attackerBalBefore = await ethers.provider.getBalance(attackerAddress);

      await helpers.time.setNextBlockTimestamp((await campaign.endAt()) + 1n);
      // attack() PHẢI thành công: guard chặn nested call, refund chính đáng vẫn chạy
      await expect(attacker.attack()).to.not.be.reverted;

      // Bằng chứng guard đã chặn: innerRevertData = selector của ReentrancyGuardTriggered
      const expectedSelector = ethers.id("ReentrancyGuardTriggered()").slice(0, 10);
      const innerData = await attacker.innerRevertData();
      expect(innerData.slice(0, 10).toLowerCase()).to.equal(expectedSelector.toLowerCase());

      // Quỹ tách đúng: attacker nhận lại đúng 1 ETH, hợp đồng rỗng, sổ cái = 0
      expect(await ethers.provider.getBalance(attackerAddress) - attackerBalBefore).to.equal(ONE);
      expect(await campaign.pledgedAmount(attackerAddress)).to.equal(0n);
      expect(await ethers.provider.getBalance(await campaign.getAddress())).to.equal(0n);
    });

    it("Forced ETH qua selfdestruct: balance > pledged, refund vẫn solvent", async function () {
      const { campaign, alice, creator } = await deployCampaign("10", DAY);
      await campaign.connect(alice).pledge({ value: ethers.parseEther("0.5") });
      const ForceEther = await ethers.getContractFactory("ForceEther");
      await ForceEther.deploy(await campaign.getAddress(), { value: ethers.parseEther("0.7") });
      expect(await ethers.provider.getBalance(await campaign.getAddress()))
        .to.equal(ethers.parseEther("1.2"));
      expect(await campaign.pledged()).to.equal(ethers.parseEther("0.5")); // không đổi
      // FAILED → backer refund đúng 0.5 ETH
      await helpers.time.setNextBlockTimestamp((await campaign.endAt()) + 1n);
      await campaign.connect(alice).refund();
      expect(await campaign.pledged()).to.equal(0n);
      // sweepExcessEther trả đúng phần ép 0.7 ETH (không đụng tiền backer)
      await expect(campaign.connect(creator).sweepExcessEther())
        .to.emit(campaign, "Sweep")
        .withArgs(creator.address, ethers.parseEther("0.7"));
      expect(await ethers.provider.getBalance(await campaign.getAddress())).to.equal(0n);
    });

    it("sweepExcessEther: chặn người lạ (Unauthorized) và revert khi không có dư", async function () {
      const { campaign, alice, creator } = await deployCampaign("10", DAY);
      const ForceEther = await ethers.getContractFactory("ForceEther");
      await ForceEther.deploy(await campaign.getAddress(), { value: ethers.parseEther("0.7") });
      await expect(campaign.connect(alice).sweepExcessEther())
        .to.be.revertedWithCustomError(campaign, "Unauthorized");
      await campaign.connect(creator).sweepExcessEther();
      await expect(campaign.connect(creator).sweepExcessEther())
        .to.be.revertedWithCustomError(campaign, "NothingToRefund");
    });

    it("SUCCESSFUL + forced ETH: claim hút trọn cả phần ép (không brick quỹ)", async function () {
      const { campaign, creator, alice } = await deployCampaign("1", DAY);
      await campaign.connect(alice).pledge({ value: ethers.parseEther("1.5") });
      const ForceEther = await ethers.getContractFactory("ForceEther");
      await ForceEther.deploy(await campaign.getAddress(), { value: ONE });
      await helpers.time.setNextBlockTimestamp((await campaign.endAt()) + 1n);
      await expect(campaign.connect(creator).claim())
        .to.emit(campaign, "Claim")
        .withArgs(creator.address, ethers.parseEther("2.5"));
    });
  });

  // ============================================================
  // 6. INVARIANT FUZZ (deterministic, có hạt)
  // ============================================================
  describe("6. Invariant fuzz", function () {
    it("80 ops ngẫu nhiên: pledged == Σ pledgedAmount && balance == pledged", async function () {
      const { campaign, alice, bob, charlie, hacker } = await deployCampaign("1000", 365n * DAY);
      const actors = [alice, bob, charlie, hacker];
      const campaignAddress = await campaign.getAddress();
      const rand = mulberry32(0xC0FFEE);

      for (let i = 0; i < 80; i++) {
        const actor = actors[Math.floor(rand() * actors.length)];
        const bal = await campaign.pledgedAmount(actor.address);

        if (rand() < 0.55 || bal === 0n) {
          const amt = ethers.parseEther((0.01 + rand() * 0.5).toFixed(6));
          await campaign.connect(actor).pledge({ value: amt });
        } else {
          // rút 1%..100% số dư hiện có
          const amt = (bal * BigInt(Math.floor(rand() * 100) + 1)) / 101n;
          if (amt > 0n) await campaign.connect(actor).unpledge(amt);
        }

        // Invariant 1: pledged == tổng số dư tất cả backer
        let sum = 0n;
        for (const a of actors) sum += await campaign.pledgedAmount(a.address);
        expect(await campaign.pledged()).to.equal(sum);
        // Invariant 2: balance hợp đồng khớp chính xác sổ cái (không mất/không tự sinh ETH)
        expect(await ethers.provider.getBalance(campaignAddress)).to.equal(sum);
      }
    });
  });

  // ============================================================
  // 7. CROWDFUNDING FACTORY — [TV2: Phần hỏi sâu]
  //    Kiểm chứng: Factory truyền msg.sender làm creator thật, cô lập
  //    storage/số dư từng chiến dịch, và cắt trang MAX_PAGE_SIZE = 100.
  // ============================================================
  describe("7. CrowdfundingFactory", function () {
    // Hàm tiện ích: deploy mới một CrowdfundingFactory và trả về 2 ví test alice, bob
    async function deployFactory() {
      const [, alice, bob] = await ethers.getSigners();
      const F = await ethers.getContractFactory("CrowdfundingFactory");
      const factory = await F.deploy();
      await factory.waitForDeployment();
      return { factory, alice, bob };
    }

    it("createCampaign: deploy thật, ghi nhận danh sách, phát event đầy đủ", async function () {
      const { factory, alice } = await deployFactory();
      const goal = ethers.parseEther("5");
      const duration = 3n * DAY;
      await expect(factory.connect(alice).createCampaign(goal, duration))
        .to.emit(factory, "CampaignCreated");                       // phát sự kiện tạo chiến dịch mới
      expect(await factory.totalCampaigns()).to.equal(1n);           // tổng số chiến dịch tăng lên 1
      const list = await factory.getCampaignsByCreator(alice.address);
      expect(list.length).to.equal(1);                               // lập chỉ mục theo ví alice
      // Địa chỉ trong danh sách PHẢI là Crowdfunding hợp lệ với creator = alice (không phải địa chỉ Factory)
      const c = await ethers.getContractAt("Crowdfunding", list[0]);
      expect(await c.goal()).to.equal(goal);
      expect(await c.creator()).to.equal(alice.address);             // chứng minh truyền msg.sender thành công
      expect((await c.endAt()) - (await c.startAt())).to.equal(duration);
    });

    it("getCampaigns: phân trang slice đúng (offset/limit)", async function () {
      const { factory, alice } = await deployFactory();
      for (let i = 0; i < 5; i++) {
        await factory.connect(alice).createCampaign(ONE, DAY);       // tạo 5 chiến dịch mẫu [0..4]
      }
      const page = await factory.getCampaigns(1, 2);                 // bỏ phần tử 0, lấy 2 chiến dịch [1, 2]
      expect(page.length).to.equal(2);
      const all = await factory.getCampaigns(0, 100);                // lấy toàn bộ 5 chiến dịch để đối chiếu
      expect(page[0]).to.equal(all[1]);
      expect(page[1]).to.equal(all[2]);
    });

    it("getCampaigns: offset >= total → trả mảng rỗng (không revert)", async function () {
      const { factory } = await deployFactory();
      const page = await factory.getCampaigns(99, 10);               // total = 0 nhưng offset = 99 -> trả [] an toàn
      expect(page.length).to.equal(0);
    });

    it("getCampaigns: limit > MAX_PAGE_SIZE bị clamp về 100 (chống RPC DoS)", async function () {
      const { factory, alice } = await deployFactory();
      for (let i = 0; i < 101; i++) {
        await factory.connect(alice).createCampaign(ONE, DAY);       // tạo 101 chiến dịch (> 100)
      }
      // Tạo hơn 100 chiến dịch để phân biệt rõ trần giới hạn trang (100) với tổng số hiện có.
      expect(await factory.totalCampaigns()).to.equal(101n);
      const page = await factory.getCampaigns(0, 150);               // yêu cầu 150 -> bị cắt còn 100
      expect(page.length).to.equal(100);
      const tail = await factory.getCampaigns(100, 150);             // trang tiếp theo lấy nốt 1 chiến dịch thứ 101
      expect(tail.length).to.equal(1);
      expect(page[99]).to.equal(await factory.deployedCampaigns(99));  // phần tử cuối trang 1 = index 99
      expect(tail[0]).to.equal(await factory.deployedCampaigns(100));  // phần tử đầu trang 2 = index 100
      expect(await factory.MAX_PAGE_SIZE()).to.equal(100n);
    });

    it("Các chiến dịch độc lập hoàn toàn về trạng thái và số dư", async function () {
      const { factory, alice, bob } = await deployFactory();
      await factory.connect(alice).createCampaign(ethers.parseEther("1"), DAY); // chiến dịch c1 của alice
      await factory.connect(bob).createCampaign(ethers.parseEther("2"), DAY);   // chiến dịch c2 của bob
      const list = await factory.getCampaigns(0, 100);
      const c1 = await ethers.getContractAt("Crowdfunding", list[0]);
      const c2 = await ethers.getContractAt("Crowdfunding", list[1]);
      await c1.connect(alice).pledge({ value: ONE });                // góp vào c1 không làm đổi sổ sách c2
      expect(await c1.pledged()).to.equal(ONE);
      expect(await c2.pledged()).to.equal(0n);                       // c2 vẫn 0 ETH
      expect(await c1.pledgedAmount(bob.address)).to.equal(0n);
    });
  });
});

