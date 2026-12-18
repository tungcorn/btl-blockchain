// Reproduce the report's normal-flow gas measurements on a private, in-process Hardhat chain.
// From repository root: npx hardhat compile; node docs/evidence/crowdfunding-gas-study.cjs <new-output.json>
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { createHash } = require('node:crypto');
const { createRequire } = require('node:module');
const project = createRequire(path.resolve('package.json'));

async function main() {
  const target = process.argv[2];
  if (!target || fs.existsSync(target)) throw new Error('Pass the path of a new JSON file.');
  assert.equal(project('./package.json').name, 'lab02-crowdfunding-smart-contract');
  const { network, ethers, artifacts } = project('hardhat');
  assert.equal(network.name, 'hardhat', 'Use only in-process Hardhat; this script resets that chain between runs.');
  assert.equal((await ethers.provider.getNetwork()).chainId, 31337n);
  const info = await artifacts.getBuildInfo('contracts/Crowdfunding.sol:Crowdfunding');
  const source = fs.readFileSync('contracts/Crowdfunding.sol', 'utf8');
  assert.equal(info.input.sources['contracts/Crowdfunding.sol'].content, source, 'Recompile the current source.');
  const compiler = info.input.settings;
  const goal = ethers.parseEther('0.01');
  const contribution = ethers.parseEther('0.003');
  const withdrawal = ethers.parseEther('0.001');
  const retained = contribution - withdrawal;
  const more = goal - retained;

  const evidence = {
    recordedAt: new Date().toISOString(),
    environment: 'In-process Hardhat; resets between replicates; unlocked test accounts. No public network or wallet extension.',
    node: process.versions.node,
    hardhat: project('hardhat/package.json').version,
    ethers: ethers.version,
    compiler: { version: info.solcVersion, optimizer: compiler.optimizer, evmVersion: compiler.evmVersion },
    chainId: 31337,
    sourceSha256: createHash('sha256').update(source, 'utf8').digest('hex'),
    goalWei: goal.toString(),
    durationSeconds: 600,
    runs: [],
  };
  for (let rep = 1; rep <= 5; rep++) {
    await network.provider.send('hardhat_reset');
    const [creator, alice] = await ethers.getSigners();
    const factory = await ethers.getContractFactory('Crowdfunding', creator);
    const campaigns = [];
    for (const label of ['success', 'failure']) {
      const c = await factory.deploy(creator.address, goal, evidence.durationSeconds);
      const receipt = await c.deploymentTransaction().wait();
      assert.equal(receipt.status, 1);
      campaigns.push({ label, c, address: await c.getAddress(), endAt: Number(await c.endAt()), deploymentHash: receipt.hash });
    }
    assert(campaigns[0].endAt < campaigns[1].endAt);
    const steps = [];
    function snapshot(c, address) {
      return Promise.all([
        c.pledgedAmount(alice.address).then(String), c.pledged().then(String),
        ethers.provider.getBalance(address).then(String), c.claimed(), c.state().then(Number), c.contributorCount().then(String)
      ]).then(([aliceWei, pledgedWei, balanceWei, claimed, state, contributors]) => ({ aliceWei, pledgedWei, balanceWei, claimed, state, contributors }));
    }
    async function record(campaign, action, submit, afterWei, afterBalance, state, claimed) {
      const { c, label, address, endAt } = campaign;
      const before = await snapshot(c, address);
      const r = await (await submit()).wait();
      assert.equal(r.status, 1);
      const block = await ethers.provider.getBlock(r.blockNumber);
      if (action === 'claim' || action === 'refund') assert.equal(block.timestamp, endAt);
      const after = await snapshot(c, address);
      assert.equal(after.aliceWei, String(afterWei));
      assert.equal(after.pledgedWei, String(afterWei));
      assert.equal(after.balanceWei, String(afterBalance));
      assert.equal(after.claimed, claimed);
      assert.equal(after.state, state);
      assert.equal(after.contributors, '1');
      steps.push({ label, action, before, after, status: r.status, hash: r.hash, block: r.blockNumber, timestamp: block.timestamp, gasUsed: Number(r.gasUsed) });
    }
    for (const item of campaigns) {
      const conn = item.c.connect(alice);
      await record(item, 'pledge', () => conn.pledge({ value: contribution }), contribution, contribution, 0, false);
      await record(item, 'unpledge', () => conn.unpledge(withdrawal), retained, retained, 0, false);
      if (item.label === 'success') await record(item, 'topup', () => conn.pledge({ value: more }), goal, goal, 0, false);
    }
    await network.provider.send('evm_setNextBlockTimestamp', [campaigns[0].endAt]);
    await record(campaigns[0], 'claim', () => campaigns[0].c.claim(), goal, 0n, 3, true);
    await network.provider.send('evm_setNextBlockTimestamp', [campaigns[1].endAt]);
    await record(campaigns[1], 'refund', () => campaigns[1].c.connect(alice).refund(), 0n, 0n, 2, false);
    evidence.runs.push({ rep, campaigns: campaigns.map(({ label, address, endAt, deploymentHash }) => ({ label, address, endAt, deploymentHash })), steps });
  }
  fs.writeFileSync(target, JSON.stringify(evidence, null, 2) + '\n', { flag: 'wx' });
  console.log('Verified 35 normal-flow receipts over 5 independent in-process runs. Wrote:', target);
}
main().catch(err => { console.error(err); process.exitCode = 1; });
