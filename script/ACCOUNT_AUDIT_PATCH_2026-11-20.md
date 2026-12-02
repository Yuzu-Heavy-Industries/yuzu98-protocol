# YuzuAccount audit patch (Gemini), applied 2026-11-20 02:45Z

Continues script/V4_RUN_PATH_AND_INK_HOOK_2026-11-19.md. Nothing deployed, nothing sent.

## What arrived
- Attachment was a PDF (yuzu98-v50-account-audit-patch.pdf, 32 pages), not a .txt. PDF text wraps long lines,
  so src/YuzuAccount.sol was NOT overwritten with the extracted text. The patch was applied as 9 edits to the
  existing file, then the result was compared token by token against the PDF's version: 0 differences apart
  from the `// ====` comment rules (absent in the PDF) and a space inside one comment.
- test/YuzuAccountAuditFixes.t.sol is Gemini's file with the PDF line wraps joined back. No logic changed.

## The 9 edits in src/YuzuAccount.sol (918 -> 940 lines)
1. new error InsufficientEthSent()
2. setAiSessionKey: _whenLive() added (reverts while frozen, gutted or not UNBOLTED)
3. queueTier3Action: reverts InvalidLimits for ACTION_ROTATE_GUARDIAN (error name is a reuse, cosmetic)
4. ACTION_SET_RECOVERY: also rejects target == address(this)
5. ACTION_ROTATE_GUARDIAN in executeTier3Action: requires a guardian signature, rejects target ==
   recoveryAddress, clears pendingGuardian and guardianRotationReadyAt
6. guardianPanicFreeze: clears pendingGuardian and guardianRotationReadyAt
7. queueGuardianChange: reverts VaultIsFrozen while frozen, rejects newGuardian == recoveryAddress
8. executeQueuedGuardianChange: reverts while frozen, reverts VaultNotLive unless UNBOLTED, rejects
   pendingGuardian == recoveryAddress
9. _updatePyth: reverts InsufficientEthSent when msg.value < fee, refunds msg.value - fee to msg.sender
   (reverts EthRescueFailed if the refund fails), also refunds everything when no update data is sent

## Tests (local, mocks, run per --match-path)
- YuzuAccountAuditFixes 4/4, Phase1-6 27/27, YuzuIntegration 10/10, YuzuAdapters 2/2, YuzuAuditFixes 7/7,
  YuzuFull17Integration 7/7. Total 57 of 57.
- The sandbox was wiped once mid-run. The first six groups (50 tests) ran on the first application of the
  patch, Full17 on a second application by the same script from the same stored source. Both produced a
  23,788-byte vault.
- YuzuAccount runtime: 23,788 bytes (was 23,332), 788 under the 24,576 limit. Other sizes unchanged:
  Treasury 19,378, Seeder 15,607, Cartridge 15,105, Companion 10,616.
- NOT run: the four Ink fork test files (YuzuInkFork, YuzuInkForkDeploy, YuzuInkForkDeployV4,
  YuzuInkForkLiveOracles). They deploy the vault, so its new bytecode is untested on the fork.
- The 4 new tests are Gemini's own. No independent tests were written for these fixes.

## Found by reading, NOT tested, AWAITING FOUNDER DECISION
Frozen vault + lost Guardian key is now permanent.
- Before: the owner could queue the 7-day rotation while frozen, execute it, and the new Guardian unfroze.
- After: queueGuardianChange and executeQueuedGuardianChange both revert while frozen. Only the Guardian can
  unfreeze. Every other exit needs the Guardian's signature or is blocked while frozen: queueTier3Action and
  the timelock path of _authorizeTier3 revert VaultIsFrozen, bolting for sale goes through executeTier3Action,
  withdrawFastLane uses _whenLive, the raid and guardianRecoveryTransfer need a Guardian signature.
- A Guardian could already cancel a pending rotation at any time with vetoGuardianRotation, so the freeze
  block adds little against a hostile owner key. Option: keep the freeze clearing the pending rotation, but
  let the owner queue and execute the 7-day rotation while frozen.

## RESOLVED 2026-11-20 03:58Z: escape hatch restored (founder decision), CODE FROZEN
Founder said yes to the option above and called the codebase frozen after this pass.
- src/YuzuAccount.sol: removed `if (guardianFrozen) revert VaultIsFrozen();` from queueGuardianChange and
  executeQueuedGuardianChange. Nothing else changed. Kept: panic freeze clears pendingGuardian and
  guardianRotationReadyAt, ACTION_ROTATE_GUARDIAN blocked on the 48h queue, UNBOLTED check on execute,
  recoveryAddress checks. File is 938 lines.
- test/YuzuAccountAuditFixes.t.sol: Gemini's test_PanicFreeze_ClearsPendingGuardianRotation_AndBlocksQueueAndExecute
  replaced by test_PanicFreeze_ClearsPendingGuardianRotation_AndFrozenRotationNeedsFull7Days. It asserts: freeze
  wipes the pending rotation and the old one reverts OpNotQueued even after its 7 days; the owner can re-queue
  while frozen with a fresh 7-day clock; the old Guardian can still veto it; one second short of 7 days reverts
  OpNotReady and the pending Guardian cannot unfreeze; BOLTED blocks execution; after execution the vault is
  still frozen, the old Guardian cannot unfreeze, the new Guardian can.
- Local, all re-run on the edited code, per --match-path: AccountAuditFixes 4/4, Phase1-6 27/27, Adapters 2/2,
  AuditFixes 7/7, Integration 10/10, Full17 7/7. Total 57 of 57.
- YuzuAccount runtime 23,771 bytes (was 23,788), 805 under the limit. Other sizes unchanged.
- Ink fork, test/YuzuInkForkDeployV4.t.sol 4/4 at block 61,648,623, no liquidity added, mock oracles at pool
  spot: deploy completes, #0000 seeded (kBTC 19 bps, USDG 16 bps short), US_BASKET #0001 completes,
  NON_US_XSTOCK completes at 170 bps short (limit 250), run() from env with v4 routes completes. The
  "live oracles as given" (eOracle + Pyth) case still reverts InvalidOraclePrice(WETH), logged as before.
- What the fork run does and does not show: the new vault bytecode deploys, registers and is seeded on the
  fork. It does not call freeze or guardian rotation there; that path is covered by the local test only.
- NOT run this pass: YuzuInkFork, YuzuInkForkDeploy, YuzuInkForkLiveOracles.
- Still open, not code: wSPYx seeding on live Chainlink (pool 772.84 vs feed 720.41), founder's own yes on the
  cartridge call-index shift, launch parameters.

## 2026-11-20 04:06Z: founder confirmations, FREEZE OFFICIAL
- Founder's own yes on the YuzuCartridge swap-and-pop call-index shift: KEEP IT. His stated handling: UI and
  keepers read the active indices each time and never cache old ones. No code change.
- Codebase officially frozen. No src, script or test changes without a new explicit request.
- Next step is the founder's: he sends the final .env and a funded deployer key, then dry-run, then broadcast.
- Still open, not code: wSPYx seeding on live Chainlink (pool 772.84 vs feed 720.41 when last read), launch
  parameters.

## Minor, unchanged
- initializeFromSeeder does not reject recoveryAddr == the vault itself (it only skips recoveryAddr ==
  guardian). The new self check covers ACTION_SET_RECOVERY only.
