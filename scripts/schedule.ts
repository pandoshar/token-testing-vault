/**
 * Prints the unlock calendar of one schedule, straight from the chain.
 *
 *   RPC_URL=http://127.0.0.1:8545 VAULT=0x... SCHEDULE_ID=1 npx tsx scripts/schedule.ts
 */
import { ethers } from "ethers";

const VAULT_ABI = [
  "function token() view returns (address)",
  "function schedules(uint256) view returns (address beneficiary,uint256 total,uint256 released,uint64 start,uint64 cliff,uint64 duration,uint64 revokedAt,bool revocable,bool revoked)",
  "function vestedAmount(uint256) view returns (uint256)",
  "function releasable(uint256) view returns (uint256)",
];
const ERC20_ABI = ["function symbol() view returns (string)", "function decimals() view returns (uint8)"];

function vestedAt(total: bigint, start: bigint, cliff: bigint, duration: bigint, t: bigint): bigint {
  if (t < start + cliff) return 0n;
  if (t >= start + duration) return total;
  return (total * (t - start)) / duration;
}

async function main() {
  const rpc = process.env.RPC_URL ?? "http://127.0.0.1:8545";
  const vaultAddr = process.env.VAULT;
  const id = BigInt(process.env.SCHEDULE_ID ?? "1");
  if (!vaultAddr) throw new Error("Set VAULT=<vault address>");

  const provider = new ethers.JsonRpcProvider(rpc);
  const vault = new ethers.Contract(vaultAddr, VAULT_ABI, provider);
  const token = new ethers.Contract(await vault.token(), ERC20_ABI, provider);
  const [symbol, decimals] = await Promise.all([token.symbol(), token.decimals()]);
  const s = await vault.schedules(id);
  const fmt = (x: bigint) => `${Number(ethers.formatUnits(x, decimals)).toLocaleString("en-US")} ${symbol}`;
  const date = (t: bigint) => new Date(Number(t) * 1000).toISOString().slice(0, 10);

  console.log(`Schedule #${id} -> ${s.beneficiary}`);
  console.log(`Total ${fmt(s.total)}, released ${fmt(s.released)}, releasable now ${fmt(await vault.releasable(id))}`);
  console.log(`Start ${date(s.start)}, cliff ends ${date(s.start + s.cliff)}, fully vested ${date(s.start + s.duration)}`);
  if (s.revoked) console.log(`REVOKED at ${date(s.revokedAt)} - vesting frozen`);
  console.log("");

  const end = s.revoked ? s.revokedAt : s.start + s.duration;
  const steps = 12n;
  const rows: { date: string; vested: string; percent: string }[] = [];
  for (let i = 0n; i <= steps; i++) {
    const t = s.start + (s.duration * i) / steps;
    const v = vestedAt(s.total, s.start, s.cliff, s.duration, t > end ? end : t);
    rows.push({ date: date(t), vested: fmt(v), percent: `${Number((v * 10000n) / s.total) / 100}%` });
  }
  console.table(rows);
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
