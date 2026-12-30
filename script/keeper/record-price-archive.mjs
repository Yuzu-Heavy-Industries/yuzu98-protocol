#!/usr/bin/env node
// Daily YuzuPriceArchive keeper. No npm dependencies: reads use fetch JSON-RPC,
// sending uses Foundry's `cast`.
//
//   NETWORK=sepolia|mainnet   (default sepolia)
//   KEEPER_PRIVATE_KEY        unset or empty forces a dry run
//   RPC_URL, PRICE_ARCHIVE, YUZU_REGISTRY, ASSETS (comma separated)  override the manifest
//
// Manifest: deployments/ink-sepolia.json or deployments/ink-mainnet.json.
import { readFileSync, existsSync } from 'node:fs';
import { spawnSync } from 'node:child_process';

const NETWORKS = {
  sepolia: { chainId: 763373, rpc: 'https://rpc-gel-sepolia.inkonchain.com', manifest: 'ink-sepolia.json' },
  mainnet: { chainId: 57073, rpc: 'https://rpc-gel.inkonchain.com', manifest: 'ink-mainnet.json' },
};
const SEL = { record: '0x3465d6d5', isPricedAsset: '0x6c2ada79' };
const ERRORS = {
  '0xe7db5b30': 'AlreadyRecordedToday',
  '0xccd5d448': 'AssetNotPriced',
  '0x96b87820': 'AssetIsPaused',
  '0x17fa8176': 'OraclePriceStale',
  '0x59bfa365': 'InvalidOraclePrice',
  '0x0fbfbae7': 'OracleDivergenceExceeded',
  '0x08c379a0': 'Error(string)',
  '0x4e487b71': 'Panic',
};
const PRIORITY_FEE_WEI = 1_000_000n; // 0.001 gwei

const network = process.env.NETWORK || 'sepolia';
const cfg = NETWORKS[network];
if (!cfg) throw new Error(`unknown NETWORK ${network}`);
const rpcUrl = process.env.RPC_URL || cfg.rpc;
const key = (process.env.KEEPER_PRIVATE_KEY || '').trim();
const dryRun = process.argv.includes('--dry-run') || !key;

const file = new URL(`../../deployments/${cfg.manifest}`, import.meta.url);
const manifest = existsSync(file) ? JSON.parse(readFileSync(file, 'utf8')) : {};
if (manifest.chainId && manifest.chainId !== cfg.chainId) throw new Error('manifest chainId mismatch');

const archive = process.env.PRICE_ARCHIVE || manifest.core?.YuzuPriceArchive;
const registry = process.env.YUZU_REGISTRY || manifest.core?.YuzuRegistry;
const listed = process.env.ASSETS
  ? process.env.ASSETS.split(',')
  : manifest.assets || [manifest.mocks?.weth, ...(manifest.mocks?.tokens || [])];
const assets = [...new Set(listed.filter(Boolean).map((a) => a.trim().toLowerCase()))];

const isAddress = (a) => /^0x[0-9a-fA-F]{40}$/.test(a || '');
if (!isAddress(archive)) throw new Error('no YuzuPriceArchive address: set PRICE_ARCHIVE or add the manifest');
if (!assets.length || !assets.every(isAddress)) throw new Error('no valid asset list: set ASSETS or add the manifest');

async function rpc(method, params) {
  const res = await fetch(rpcUrl, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ jsonrpc: '2.0', id: 1, method, params }),
    signal: AbortSignal.timeout(20_000),
  });
  if (!res.ok) throw new Error(`RPC HTTP ${res.status} on ${method}`);
  const body = await res.json();
  if (body.error) {
    const err = new Error(body.error.message);
    err.code = body.error.code;
    err.data = body.error.data;
    throw err;
  }
  return body.result;
}

const word = (address) => address.slice(2).toLowerCase().padStart(64, '0');
const call = (to, data) => rpc('eth_call', [{ to, data }, 'latest']);

function revertReason(err) {
  // Only a real revert is a SKIP; transport and rate limit errors must fail the run
  if (err.code !== 3 && !/revert/i.test(err.message)) throw err;
  const data = typeof err.data === 'string' ? err.data : '';
  return ERRORS[data.slice(0, 10)] || data.slice(0, 10) || err.message;
}

const chainId = Number(await rpc('eth_chainId', []));
if (chainId !== cfg.chainId) throw new Error(`RPC is chain ${chainId}, expected ${cfg.chainId}`);
if ((await rpc('eth_getCode', [archive, 'latest'])) === '0x') throw new Error('no code at PRICE_ARCHIVE');

console.log(`network=${network} chainId=${chainId} archive=${archive} mode=${dryRun ? 'dry-run' : 'send'}`);

const fromMockList = !process.env.ASSETS && !manifest.assets;
let ignored = 0;
const passing = [];
for (const asset of assets) {
  if (isAddress(registry) && BigInt(await call(registry, SEL.isPricedAsset + word(asset))) === 0n) {
    // The testnet manifest also lists a route-only token: it is not part of the priced asset set
    if (fromMockList) {
      console.log(`IGNORE ${asset} in manifest token list but not a priced asset`);
      ignored++;
    } else console.log(`SKIP ${asset} not registered as a priced asset`);
    continue;
  }
  try {
    const out = await call(archive, SEL.record + word(asset));
    const price = BigInt('0x' + out.slice(66, 130));
    passing.push(asset);
    console.log(`PASS ${asset} price18=${price}`);
  } catch (err) {
    console.log(`SKIP ${asset} ${revertReason(err)}`);
  }
}
console.log(`${passing.length}/${assets.length - ignored} pass`);

if (!dryRun && passing.length) {
  const block = await rpc('eth_getBlockByNumber', ['latest', false]);
  const maxFee = BigInt(block.baseFeePerGas) * 2n + PRIORITY_FEE_WEI;
  const sent = spawnSync(
    'cast',
    [
      'send', archive, 'recordBatch(address[])', `[${passing.join(',')}]`,
      '--rpc-url', rpcUrl,
      '--private-key', key,
      '--gas-price', String(maxFee),
      '--priority-gas-price', String(PRIORITY_FEE_WEI),
      '--json',
    ],
    { encoding: 'utf8', timeout: 180_000 },
  );
  const redact = (s) => String(s || '').split(key).join('[redacted]').split(key.replace(/^0x/, '')).join('[redacted]');
  if (sent.error || sent.status !== 0) {
    console.error(`send failed: ${redact(sent.error?.message || sent.stderr)}`);
    process.exit(1);
  }
  const receipt = JSON.parse(sent.stdout);
  console.log(`tx=${receipt.transactionHash} status=${receipt.status}`);
  if (Number(receipt.status) !== 1) process.exit(1);
}
