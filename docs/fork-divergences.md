# Fork divergences

This fork-only ledger owns which differences between this fork and upstream [kunchenguid/firstmate](https://github.com/kunchenguid/firstmate) are deliberate.
README "Fork: what differs" stays the owner of user-visible fork behavior; an entry here names its README bullet rather than restating it, and adds the class, seam, guard, and upstream position.
The [upstream integration checklist](upstream-integration.md) runs every guard named here and classifies each shared-file difference against these entries.

Divergence from upstream is a cost to weigh, not a hard gate.
A divergence is justified when it serves reliable local use, familiar tools, or less prescriptive workflows and no upstream option achieves it, taking the upstreamable shape wherever that shape is free.
A divergence should be resisted when an upstream mechanism or option already covers it, or when a free upstreamable shape was not taken; alignment never justifies contorting a design.
A fork PR that adds or widens a difference in a shared file names the entry it adds or extends here, or says why the difference is incidental, and states its upstream cost.

Classes:

- `intended`: kept indefinitely; an upstream change that breaks its guard is adapted to keep this behavior, never the reverse.
- `carried`: a fork fix or port kept only until upstream ships an equivalent; each integration run checks whether it can be dropped.
- `incidental`: no reason to differ; realign when convenient.

A `Seam:` claims only the hunks that carry its entry's behavior, not the whole file; a hunk in a file shared with upstream that no entry's scope covers, or a fork-only path that no entry's `Seam:` or `Guard:` and no incidental item names, is unclassified, and the integration run reports it.
An entry whose convergence is still under investigation says so in its `Class:` line and is not a decision.

Each entry has these one-line fields: `Intent:` with its source, `Class:`, `Seam:` naming the files (fork-only or shared), `Guard:` naming the test that fails if the divergence is lost (or `none`, which is itself a finding), and `Upstream:` with what upstream does instead and, for carried entries, what would let the fork drop it.

## Intended

### xo-identity

- Intent: restrained operational identity and preferred report commands; README "XO identity".
- Class: intended.
- Seam: identity and voice wording in `AGENTS.md`, `README.md`, `GROK_BOT.md`, `VISION.md`, the ahoy, bearings, afk, captain-hold-lifecycle, quiet, and fmx-respond skills, the Ops board labels, captain-facing startup, inbox, and report-hint wording, and their related documentation (shared); `.agents/skills/report/`, `.agents/skills/ops/`, and `assets/xo-banner.png` plus their documentation inventory rows (fork-only).
- Guard: `bin/fm-doc-audience-check.sh` checks skill entry links; `tests/fm-pi-branch-extension.test.sh` preserves the no-op reply boundary; semantic voice and alias equivalence remain instruction-driven.
- Upstream: Firstmate identity with `/ahoy` and `/bearings`; keep technical identifiers and existing command implementations so integrations need only reconcile wording and the two entry points.

### gh-not-gh-axi

- Intent: GitHub operations use plain `gh`; README "No required `gh-axi`".
- Class: intended.
- Seam: `bin/fm-pr-merge.sh`, `bin/fm-bootstrap.sh`, and the `gh-axi` wording in `bin/fm-brief.sh`, `bin/fm-dod-lib.sh`, `bin/fm-project-mode.sh`, `bin/fm-teardown.sh`, the timing-artifact download in `docs/fm-test-portable-shards.md`, and the bearings, bootstrap-diagnostics, project-management, and secondmate-provisioning skills (shared); upstream's optional, inert `gh-axi` fallback in `fm_pr_github_read_record` is deliberately kept; the shared branch-to-PR lookup used by teardown and the optional health monitor uses plain `gh` JSON.
- Guard: `tests/fm-bootstrap.test.sh` `test_dropped_tools_are_not_required`.
- Upstream: requires `gh-axi`.

### no-chrome-devtools-axi

- Intent: browser work uses harness browser tools or Playwright; README "No required `chrome-devtools-axi`".
- Class: intended.
- Seam: `bin/fm-bootstrap.sh`, the browser line in `bin/fm-brief.sh`, and the bootstrap-diagnostics skill (shared).
- Guard: `tests/fm-bootstrap.test.sh` `test_dropped_tools_are_not_required`.
- Upstream: requires `chrome-devtools-axi`.

### optional-lavish-axi

- Intent: Lavish is optional, off by default, hook-free, version-pinned, and loopback-only unless the home names one address such as its tailnet address; chat stays the primary answer path, and an answers board carries decision cards only; README "Optional `lavish-axi`".
- Class: intended.
- Seam: `bin/fm-lavish-lib.sh` and `bin/fm-lavish.sh` (fork-only), `bin/fm-bearings-board.sh`, `.agents/skills/bearings/assets/board-template.html`, the scout-brief Lavish line and `--lavish` in `bin/fm-brief.sh`, the Lavish install hint and toggle line in `bin/fm-bootstrap.sh` (plus the `lavish-reply-compatible` probe that `bin/fm-procevent-lavish.sh` calls), `bin/fm-config-inherit-lib.sh`, the pinned environment in `bin/fm-procevent-lavish.sh`, fork-only `docs/lavish.md`, `docs/verification/lavish-remote-forward.md`, and `docs/verification/lavish-tailnet.md`, the live test's family entry in `bin/fm-test-run.sh`, and the Lavish wording in the bearings, bootstrap-diagnostics, captain-hold-lifecycle, operational-home-layout, and process-event-sources skills (shared).
- Guard: `tests/fm-lavish.test.sh`; `tests/fm-bearings-board.test.sh` `test_build_does_not_invoke_lavish` and the Lavish mode tests; `tests/fm-brief.test.sh` `test_scout_lavish_follows_toggle_and_override`; `tests/fm-bootstrap.test.sh` `test_dropped_tools_are_not_required` and `test_lavish_opt_in_reports_unavailable_cli`; `tests/fm-procevent.test.sh`, whose upstream legacy-reply stand-ins report the pin, with "an off-pin older Lavish is refused before any reply is posted"; live, `tests/fm-bearings-board-lavish-live-e2e.test.sh`.
- Upstream: requires `lavish-axi`, installs it with `setup hooks`, reports its version floors at bootstrap, always drives an interactive board with merge and dispatch controls, and lets Lavish bind a Tailscale address by default.
  The URL snapshot feature ([upstream #8294](https://github.com/kunchenguid/firstmate/pull/8294)), its skill, assets, scripts, tests, and documentation are omitted because it requires the dropped `chrome-devtools-axi` dependency and invokes Lavish outside the pinned wrapper.

### no-mistakes-optional

- Intent: no required pipeline; `no-mistakes` delivery tokens ship as `direct-PR` unless `config/no-mistakes` opts in; README "No required `no-mistakes`".
- Class: intended.
- Seam: `bin/fm-dod-lib.sh`, `bin/fm-brief.sh` (including the `config/wait-no-turns` waiting section, which names no-mistakes wait commands only in a pipeline ship brief), `bin/fm-promote.sh`, `bin/fm-spawn.sh`, `bin/fm-project-mode.sh` (the registry and default remap to `direct-PR`), `bin/fm-home-seed.sh` (no pipeline initialization), `bin/fm-bootstrap.sh`, `bin/fm-pr-check.sh`, `bin/fm-remote-home-provision.sh`, `bin/fm-teardown.sh`, `bin/fm-test-run.sh`, the optional validation-progress read in `bin/fm-rex-marks.sh`, `bin/fm-crew-state.sh`, `bin/fm-inactive-reconcile.sh`, the no-mistakes wording in shared skills under `.agents/skills/` (including the delivery sentence in the firstmate-self-repo skill) and their harness references, the `CONTRIBUTING.md` required-checks line, and the `VISION.md` Scope line (shared); upstream's `.github/workflows/no-mistakes-required.yml` and its `tests/fm-no-mistakes-required.test.sh` compliance test are deleted.
- Guard: `tests/fm-brief.test.sh` `test_no_mistakes_*` and `test_workers_wait_without_spending_turns`; `tests/fm-task-delivery.test.sh` `test_no_mistakes_*`; `tests/fm-bootstrap.test.sh` `test_no_mistakes_opt_in_reports_unavailable_cli`.
- Upstream: requires the no-mistakes pipeline for every ship and enforces its minimum version at bootstrap.

### presentation-receipts

- Intent: every captain-facing call is re-verified at presentation time, and anything that cannot be verified is visibly marked rather than silently shown as true.
- Class: intended.
- Seam: the `recheck` subcommand and `fm-presentation-receipt.v1` contract in `bin/fm-captain-hold.sh`, the `captain` marker and `receipt` attachment in `bin/fm-bearings-snapshot.sh`, the receipt validation and publish-time recheck pass in `bin/fm-bearings-board.sh`, and the receipt rendering in `.agents/skills/bearings/assets/board-template.html` (shared); the matching contract lines in the captain-hold-lifecycle and bearings skills, `docs/captain-hold-lifecycle.md`, and `tests/fm-captain-hold-recheck.test.sh` (fork-owned hunks).
- Guard: `tests/fm-captain-hold-recheck.test.sh` covers the receipt producer, snapshot attachment and captain-gate marking, board publish-time recheck and expiry, foreign-owner unknowns, and malformed-receipt refusal.
- Upstream: presents captain calls as composed without a publish-time re-verification receipt; an upstreamable shape would keep the receipt producer as one appended `recheck` subcommand and the snapshot/board passes as additive fields, but the schema, verdict vocabulary, and per-check rules are fork-authored and upstream has no equivalent to merge with.

### reviewed-worker-permissions

- Intent: `config/crew-permissions` (automatic review by default, manual review as an option) replaces upstream's `config/claude-permission-mode` and `config/codex-approval-mode`, so pane-backed Claude and Codex worker launches never bypass permissions, while agy and Devin have their own entries below and other harnesses such as OpenCode, Cursor, Muse, Rovo, Command Code, and Polytoken keep upstream's unattended launch; README "Reviewed worker permissions".
- Class: intended.
- Seam: permission resolution and `launch_template` in `bin/fm-spawn.sh`, the omitted upstream bypass-only failover helper and suite, and `docs/configuration.md` (shared).
- Guard: `tests/fm-spawn-dispatch-profile.test.sh` `test_worker_permission_modes`, `test_invalid_worker_permissions_refuse`, and `test_upstream_claude_permission_mode_file_cannot_select_bypass`; `test_claude_exclude_tools_leave_the_rest_of_the_launch_unchanged` checks that tool exclusions keep the reviewed mode; the negative bypass assertions in `tests/fm-claude-trust.test.sh`.
- Upstream: bypasses permissions by default, with model-reviewed opt-ins for Claude and Codex and a bypass-failure recovery command; XO keeps its reviewed defaults and omits the redundant bypass-only failover helper and tests; upstream's separate Codex restricted setting is represented by the fork's existing manual review posture; its task-channel `--add-dir` grant for Claude launches (upstream #5884) is taken beside the fork's state and task-data grant for Codex and secondmates, and replaces that grant for Claude ships and scouts under [claude-add-dir-channel-trust](#claude-add-dir-channel-trust).

### codex-reviewed-launch

- Intent: Pane-backed Codex workers launch with `--approve-for-me`, or with manual review when `config/crew-permissions` is `manual`, never with approvals and sandbox bypassed; README "Reviewed worker permissions".
- Class: intended.
- Seam: the Codex arms of `launch_template` in `bin/fm-spawn.sh` (shared) print the selected permission flags in place of upstream's `--dangerously-bypass-approvals-and-sandbox`; an alternative would keep the template lines byte-identical to upstream and substitute the flags at launch time instead.
  The automatic-review brief also carries sandbox retry guidance from `fm_brief_codex_reviewed_sandbox` in `bin/fm-dod-lib.sh`, added by `bin/fm-spawn.sh` and described in the Codex harness reference (shared).
- Guard: `tests/fm-spawn-dispatch-profile.test.sh` `test_worker_permission_modes`, `test_codex_secondmate_launch_keeps_the_hook_layer`, and the sandbox-guidance cases.
- Upstream: launches Codex with `--dangerously-bypass-approvals-and-sandbox` by default and offers `config/codex-approval-mode=approve-for-me`; XO keeps `config/crew-permissions` as its single setting, including manual review and the task sandbox guidance.

### agy-permission-posture

- Intent: new agy Auto workers use verified native review plus deterministic task constraints; legacy worker records retain audit and decision retirement, with execution and relaunch refused pending explicit recovery.
  The policy distinguishes source reads from directory names, tool-version metadata and bound completion attestations; its header owns the narrow read-scope exceptions.
  Native launch uses upstream's interactive prompt shape for readiness, with the real brief withheld until activation.
  One bounded native guard qualifies the exact executable/model/effort/backend; observer and accept-edits signals remain explicit upgrade/legacy checks.
- Class: intended.
- Seam: fork-only `bin/fm-agy-lib.sh`, `bin/fm-agy-native-lib.sh`, `bin/fm-agy-native.py`, `bin/fm-agy-admission.sh`, `bin/fm-agy-admission.py`, `bin/fm-agy-permission-policy.sh` with its exact routine-task allowance `bin/fm-agy-routine-lib.sh`, `bin/fm-command-policy-lib.sh` with its credential-access classifier `bin/fm-credential-access-lib.sh` and `bin/fm-credential-access.mjs` (shared with the Devin layer) and their fixture `tests/credential-policy-helpers.sh`, `bin/fm-judge-tier-lib.sh`, and `bin/fm-agy-audit.sh`, including executable-bound admission, generation-bound approval evidence and cleanup audit, with fixtures in `tests/agy-admission-helpers.sh` and `tests/agy-live-helpers.sh`, plus small spawn hooks in `bin/fm-spawn.sh` and the audit prerequisite in `docs/configuration.md` (shared).
- Guard: `tests/fm-agy-native.test.sh` with its `tests/agy-native-terminal-fixture.py`, `tests/fm-agy-harness.test.sh`, `tests/fm-agy-admission.test.sh`, and the opt-in `tests/fm-agy-native-live-e2e.test.sh`; `tests/fm-agy-permission-policy.test.sh` covers read-scope exceptions, binding checks, historical audit and decision retirement while legacy launch and admission refuse recovery records.
- Limit: live No/reconciliation proof covers agy 1.4.7 with Flash High on Herdr; the [verification record](verification/runtime-backends-fork.md#native-auto-workers) owns other model/backend limits and adversarial fixture coverage.
- Upstream: its own agy adapter has no fork permission layer.

### devin-permission-layer

- Intent: Devin workers run in reviewed mode behind firstmate's permission hook, never in bypass.
- Class: intended.
- Seam: fork-only `bin/fm-devin-permission-policy.sh` and `bin/fm-devin-lib.sh`, plus small spawn hooks in `bin/fm-spawn.sh` (shared).
- Guard: `tests/fm-devin-permission-policy.test.sh`; the opt-in live guard `tests/fm-devin-permission-policy-live-e2e.test.sh`.
- Upstream: its own Devin adapter launches with `--permission-mode dangerous`.

### read-only-web-lookups

- Intent: the agy and Devin permission layers approve GET-shaped fetches for any host, so read-only web lookups are not blocked by a host allowlist.
- Class: intended.
- Seam: the fork-only agy and Devin policy libraries listed above.
- Guard: `tests/fm-agy-permission-policy.test.sh`; `tests/fm-devin-permission-policy.test.sh`.
- Upstream: no equivalent layer.

### no-global-harness-settings-writes

- Intent: never write the captain's global `~/.gemini` settings.
- Class: intended.
- Seam: upstream's `bin/fm-agy-trust.sh`, which pre-registers worktrees in `~/.gemini/antigravity-cli/settings.json`, is deleted.
- Guard: `tests/fm-spawn-prelaunch-rollback.test.sh` and `tests/fm-busy-adapter-wiring.test.sh` exercise agy and gemini spawn settings.
- Upstream: pre-registers each agy worktree in the global settings file.

### away-merge-grants

- Intent: while the away-posture record exists, a merge proceeds only for a `yolo` task or one granted with `--grant` at `/afk`, and the away words never grant a merge; `AGENTS.md` section 7.
- Class: intended.
- Seam: the merge-grant list in `bin/fm-afk-contract.sh`, the away-mode gate in `bin/fm-merge-authority-lib.sh` and `bin/fm-pr-merge.sh`, the `yolo` and `away-grant` authority values in `bin/fm-merge-outcome-lib.sh` and `bin/fm-contributions.jq`, and the away merge rule in `bin/fm-branch-prompt.sh` (shared).
- Guard: `tests/fm-afk-contract.test.sh` `test_merge_grants_come_only_from_the_grant_flag`; `tests/fm-pr-merge.test.sh` `test_away_grant_and_yolo_and_hold_for_return`; `tests/fm-contributions.test.sh`.
- Upstream: keeps no per-task merge-grant list and lets the away session merge green work under its reading of the away words; its rule that a quiet-mode record keeps merges attended (upstream #6064) is taken ahead of the fork's grant check.

### remote-less-local-only

- Intent: explicit `local-only` ships start from local `main` or `master` with no remote, refusing dirty or divergent bases; README "Remote-less local work".
- Class: intended.
- Seam: pool-base handling in `bin/fm-spawn.sh` and its `local_default_branch` helper in `bin/fm-ff-lib.sh` (shared), plus the fixture origins that the non-local-only cases in `tests/fm-spawn-orca-worktree.test.sh` need (shared).
- Guard: `tests/fm-spawn-pool-base-freshen.test.sh` `test_originless_pool_launches_without_a_freshness_fetch` and `test_originless_dirty_pool_refuses_without_discarding_work`.
- Upstream: launches an originless pooled slot on whatever commit it holds, without starting from local `main` or `master` or refusing a divergent base; its refusal of `--base-branch` on an originless slot is taken.

### durable-approval-waits

- Intent: completed ship work awaiting merge stays tracked, visible in Bearings, and quietly supervised after its worker is verified stopped; README "Durable approval waits".
- Class: intended.
- Seam: `bin/fm-captain-hold.sh`, including the completed-ship exception to self-inventory rejection, `bin/fm-busy-lib.sh`, and the watcher (shared).
- Guard: fork-only `tests/fm-captain-hold-completed-ship.test.sh`, `tests/fm-watch-completed-ship-hold.test.sh`, and `tests/fm-fleet-snapshot-captain-hold.test.sh`.
- Upstream: no completed-ship hold; its origin-bound inventory validation is retained, with a narrow exception for a completed ship inventorying its own durable approval hold.

### upstream-integration-tooling

- Intent: upstream arrives through real-merge integration runs and the updater only fast-forwards; README upstream integration paragraph.
- Class: intended.
- Seam: fork-only `docs/upstream-integration.md`, `docs/fork-divergences.md`, `bin/fm-upstream-callsite-scan.sh`, and `bin/fm-upstream-removed-helper-scan.sh`, plus the updater skill (shared).
- Guard: fork-only `tests/fm-upstream-callsite-scan.test.sh` and `tests/fm-upstream-removed-helper-scan.test.sh`.
- Upstream: not applicable.

### fork-documentation

- Intent: the fork's prose describes the fork rather than upstream: README "Fork: what differs" and every fork wording in shared prose that states the behavior of another entry here, plus the inventory rows that register fork-only prose.
- Class: intended.
- Seam: any shared prose surface, including `README.md`, `AGENTS.md`, `CONTRIBUTING.md`, `VISION.md`, `docs/` (for example `docs/configuration.md`, `docs/architecture.md`, and `docs/scripts.md`), and skill prose under `.agents/skills/`, limited to hunks that describe another entry's behavior, plus the Polytoken license comment in `bin/fm-spawn.sh`, which drops upstream's dated operator-decision note to keep the public surface free of operator-direction narrative; fork-only records such as `docs/verification/runtime-backends-fork.md`, replacing upstream-only `docs/verification/agy.md` and `docs/verification/devin.md` evidence that describes different adapter behavior; and the `docs/documentation-audiences.json` rows that classify fork-only surfaces such as this ledger and `docs/upstream-integration.md`, while any other hunk in these files is classified on its own.
- Guard: none; the integration run's ledger-update step reviews these files against the fork each run.
- Upstream: describes upstream's own tools, pipeline, and permission defaults.

### private-incident-evidence

- Intent: incident evidence stays in private task reports, and public PR text carries at most a sanitized reproduction.
- Class: intended.
- Seam: the two evidence-placement lines in `.agents/skills/firstmate-coding-guidelines/SKILL.md`, and the reusable hand-back regression commands in `docs/verification/supervision.md`, replacing upstream's session-operation transcript (shared).
- Guard: none; the integration run's ledger-update step reviews the skill each run.
- Upstream: allows incident evidence in PR text.

### publish-gate

- Intent: pushes, commit messages, and public PR text pass a configurable publish gate, with a larger body cap only for verified upstream integration records; `docs/configuration.md` "Publish guard".
- Class: intended.
- Seam: fork-only `bin/fm-publish-gate.sh`, `bin/fm-publish-judge.sh`, `bin/fm-gh-publish-policy.mjs`, `bin/fm-gh-publish-exec.mjs`, `bin/fm-git-publish-exec.mjs`, `bin/fm-no-mistakes-body.mjs`, `bin/fm-install-gitleaks.sh`, and `.github/workflows/pr-text.yml`, plus the `publish-identity` job in `.github/workflows/ci.yml`, the publish-policy hunks in `bin/fm-arm-pretool-check.sh` (shared), where a command the publish policy must see fails closed, the nested publish-guard inheritance in `bin/fm-config-inherit-lib.sh` and `bin/fm-remote-inherit.sh`, and the gate hunks in `bin/fm-git-strip-ai-trailers.sh` and `bin/fm-spawn.sh` (shared), where `config/keep-ai-trailers` skips only the trailer strip and the per-task hooks stay installed so the gate still runs, plus the neutral marked-cwd fixture in `tests/fm-backend-paseo.test.sh`.
  Worker coverage without a trusted hook path: fork-only `bin/fm-gh-worker-guard.sh`, the Codex, OpenCode, and Abacus AI checked `gh` shim and Codex `allow_login_shell=false` hunks and the Grok global publish hook hunk in `bin/fm-spawn.sh`, and the shim cleanup hunks in `bin/fm-teardown.sh` and `bin/fm-control-lib.sh` (shared).
  Inside the gate, `TRAILER_EXEMPT_COMMITS` accepts upstream's own co-author trailers on the exact squashed PR 119 sync commit `58bfd65550e9fda41b06c06293353c2702b1d26d` only, while every other scan still runs on it; that entry is keyed to the one commit, never a pattern, so real leaks stay refused.
  Primary-hook stand-down preserves the independent shell publication policy through `bin/fm-arm-pretool-check.sh`; worker-specific hook registrations retain their own policy.
- Guard: fork-only `tests/fm-publish-gate.test.sh`, including its `test_squash_sync_trailer_exemption_is_exact_sha` case, `tests/fm-publish-judge.test.sh`, and `tests/fm-spawn-identity-pin.test.sh`; the keep-ai-trailers cases in `tests/fm-spawn-dispatch-profile.test.sh`; the publish fail-closed cases in `tests/fm-arm-pretool-check.test.sh`; fork-only `tests/fm-pi-worker-publish-policy-live-e2e.test.sh`; `test_worker_gh_shim` in `tests/fm-publish-gate.test.sh`, the Codex and OpenCode launch cases in `tests/fm-spawn-dispatch-profile.test.sh`, and `test_grok_publish_hook_checks_worker_gh_writes` in `tests/fm-grok-harness.test.sh`.
- Upstream: has no publish gate, and `config/keep-ai-trailers` removes the per-task hooks entirely.

### approved-publish-runner

- Intent: a worker runs its task's captain-approved publication itself once the approval is recorded, with the captain running it by hand as the fallback; `firstmate-coding-guidelines` "Upstream no-mistakes submissions".
- Class: intended.
- Seam: fork-only `bin/fm-approved-publish.sh` and its own-task approval in `bin/fm-command-policy-lib.sh`, plus the `decision` read in `bin/fm-captain-hold.sh`, the per-task allowance in `bin/fm-spawn.sh`, and the approval sentence in the captain-hold-lifecycle skill (shared).
- Guard: fork-only `tests/fm-approved-publish.test.sh`; the approved-publish allowance case in `tests/fm-busy-adapter-wiring.test.sh`; the approved-publish forms in `tests/fm-devin-permission-policy.test.sh` `test_worker_contract_is_instant_approved`.
- Upstream: has no approval-checked publish runner; its contribution steps publish through its own required pipeline.

### devin-and-agy-first-class

- Intent: Devin and agy are routine worker runtimes.
- Class: intended.
- Seam: fork-only `bin/fm-devin-lib.sh`, `bin/fm-agy-lib.sh`, `bin/fm-agy-hook.sh`, `tests/fm-tmux-submit-busy-agy.test.sh`, and `tests/agy-primary-live-probe.py` and its recorder `tests/agy-primary-live-observer.py`, plus the shared worker launch, permission, busy-state, composer, control, model and identity integration named by the adapter references.
- Guard: `tests/fm-devin-harness.test.sh`; `tests/fm-agy-harness.test.sh`; `tests/fm-composer-agy.test.sh`; `tests/fm-dispatch-resolve.test.sh`; `tests/fm-tmux-submit-busy-agy.test.sh`; the opt-in live guards `tests/fm-agy-primary-live-e2e.test.sh` and `tests/fm-agy-observer-live-e2e.test.sh`.
- Upstream: ships its own Devin and agy adapters; how much of the fork's mechanics to keep is the open question in the carried entries below.

### remote-check-runner

- Intent: lint and behavior tests can run against committed HEAD on a configured Linux runner; `CONTRIBUTING.md` Development.
- Class: intended.
- Seam: fork-only `bin/fm-remote-check.sh`, its configuration and script-reference prose, and the remote-lint instruction in `.agents/skills/firstmate-coding-guidelines/SKILL.md`.
- Guard: fork-only `tests/fm-remote-check.test.sh`.
- Upstream: no equivalent remote-check entry point.

### private-local-skills

- Intent: installation-specific skills remain untracked and are discoverable in worker briefs.
- Class: intended.
- Seam: the `.agents/skills/local-*/` ignore rule in `.gitignore` and local-skill discovery in `bin/fm-brief.sh`.
- Guard: `tests/fm-brief.test.sh` local-skill listing case.
- Upstream: no local-skill brief inventory.

### dispatch-lanes

- Intent: crew dispatch configuration chooses each lane's model classes, live worker caps, shared cap groups, and unmetered ranking priority while code chooses the provider route by quota; the resolver can use an OpenRouter transport, runs an optional guided top-lane check that also records a shadow pick, and records private call history with cleanup outcomes; `docs/configuration.md` "Lanes and model classes" and "Top-lane check".
- Class: intended.
- Seam: fork-only `bin/fm-dispatch-lanes-lib.sh`, `bin/fm-dispatch-history-lib.sh`, `bin/fm-dispatch-check-lib.sh`, and `docs/examples/crew-dispatch-lanes.json`, plus the lane hunks in `bin/fm-dispatch-resolve.sh` (`--lane`, `--exclude-family`, `--data-tag`, lane evaluation, live caps, unmetered ranking, the OpenRouter transport, and call history), the explicit-provider OpenRouter Decisions transport alongside the home-only implicit fallback and the transport evidence in `docs/verification/dispatch-resolve.md`, the history write in `bin/fm-spawn.sh`, the outcome write in `bin/fm-teardown.sh`, `bin/fm-bootstrap.sh` (lane validation and verbose facts), and `bin/fm-spawn.sh` (`model_family=` meta), the lane prose in `docs/configuration.md`, `docs/architecture.md`, and `docs/scripts.md`, the lane procedure and trigger in `.agents/skills/quota-array-dispatch/SKILL.md` and `.agents/skills/agent-skill-trigger-index/SKILL.md`, the template row in `docs/documentation-audiences.json`, and the library's guard selection in `bin/fm-test-run.sh` (shared).
- Guard: `tests/fm-dispatch-resolve.test.sh` lane, cap, unmetered-ranking, OpenRouter, top-lane check, and history cases; `tests/fm-bootstrap.test.sh` lane validation rows, lane verbose facts, and `test_crew_dispatch_lanes_template_is_valid`; `tests/fm-spawn-dispatch-profile.test.sh` `test_lane_route_records_model_family` and the history cases.
- Upstream: rules name concrete profiles or profile arrays only, with no model classes, lanes, experiments, data policies, or second-opinion family exclusion; its explicit provider/model transport is taken alongside the fork's existing implicit home-key opt-in.

### opencode-v2-workers

- Intent: OpenCode crewmates and scouts run on OpenCode V2 through a Firstmate-owned plugin and per-spawn private config, the primary stays on the legacy OpenCode V1 path, and OpenCode secondmates are refused before launch; README prerequisites and the OpenCode harness reference.
- Class: intended.
- Seam: fork-only `.opencode/plugins/lib/fm-process.js`, `.opencode/plugins/lib/fm-v2-plugin.js`, `.opencode/plugins/lib/fm-launch-model.js`, `tests/opencode-model-fixture.mjs`, `tests/opencode-model-live.sh`, `tests/opencode-v2-live.sh`, and `tests/opencode-v2-herdr-live.sh`, plus the OpenCode hunks in `bin/fm-spawn.sh`, `bin/fm-composer-lib.sh`, `bin/fm-control.sh`, `bin/fm-control-lib.sh`, `bin/fm-harness.sh`, `bin/fm-busy-event.sh` (`--if-seq`), `bin/fm-busy-lib.sh`, `bin/fm-remote-doctor.sh`, `bin/fm-remote-entrypoint.sh`, `bin/fm-remote-secondmate-control.sh`, and the legacy `.opencode/plugins/fm-primary-*.js` modules, the omitted upstream V2 primary entry points, the ordered busy-event queue in the generated V2 worker plugin, the event-subscription cleanup and awaited tool-hook registration in the shared upstream helper `.opencode/plugins/lib/fm-opencode2.js`, the shared upstream fixture `tests/opencode-v2-live-fixture.py` retargeted at the worker plugin, the OpenCode harness reference, its evidence in `docs/verification/runtime-backends.md` and `docs/verification/supervision.md`, and the "OpenCode V1" primary wording in shared docs (shared).
- Guard: `tests/fm-spawn-dispatch-profile.test.sh` `test_opencode_*` cases; `tests/fm-control-relaunch.test.sh` `test_opencode_*` cases; `tests/fm-spawn-prelaunch-rollback.test.sh` `test_opencode_*` cases; `tests/fm-composer-lib.test.sh` `test_matrix_opencode_leftbar_signals`; `tests/fm-busy-adapter-wiring.test.sh` `test_opencode_plugin_semantic_lifecycle`, `test_opencode_plugin_applies_events_in_emission_order`, `test_opencode_v2_cleanup_aborts_the_stream_and_reports_failures`, `test_opencode_v2_boundary_registers_tool_hook_before_setup_resolves`, and `test_secondmate_opencode_is_refused_without_busy_wiring`; `tests/fm-busy-state.test.sh` sequence cases; `tests/fm-remote-doctor.test.sh`; live, `tests/fm-opencode-primary-live-e2e.test.sh`, whose token-free half drives `tests/opencode-v2-live-fixture.py` and whose credentialed half drives `tests/opencode-v2-live.sh`.
- Upstream: supports both OpenCode major versions and V2 primary plugins; XO shares its V2 event and tool helper and live-fixture technique but retains its verified worker-only V2 adapter, private plugin configuration, shutdown-aware session identity, bare launch with guarded brief delivery, and deferred V2 primary/secondmate boundary until those guarantees have equivalent proof.

### native-launch-optins

- Intent: per-task native launch options select Codex Ultra, Claude ultracode, or a native goal for crewmates and scouts, and a secondmate refuses Ultra before it stops or routes; the Claude and Codex harness references.
- Class: intended.
- Seam: the opt-in hunks in `bin/fm-spawn.sh`, `bin/fm-harness.sh`, `bin/fm-control.sh`, `bin/fm-control-lib.sh`, `bin/fm-secondmate-restart.sh`, `bin/fm-remote-secondmate-control.sh`, and `bin/fm-composer-lib.sh`, their rows in `docs/configuration.md` and the model-and-effort, Claude, and Codex harness references, their evidence in `docs/verification/runtime-backends.md`, and the live test's family entry in `bin/fm-test-run.sh` (shared).
- Guard: `tests/fm-spawn-dispatch-profile.test.sh` ultra, ultracode, and goal cases; `tests/fm-control-relaunch.test.sh` `test_native_ultra_relaunch_preserves_profile_and_rejects_before_stop` and `test_secondmate_codex_ultra_refuses_before_stop`; `tests/fm-secondmate-restart.test.sh` ultra cases; `tests/fm-worker-account.test.sh` `test_ultracode_probe_uses_the_worker_account_environment`; the opt-in live guard fork-only `tests/fm-worker-launch-optins-live-e2e.test.sh`.
- Upstream: accepts Ultra only for Pi with an explicit `codex-native/<model>` model, and has no Claude ultracode or native goal option.

### quota-routing-eligibility

- Intent: a quota-ranked route is eligible only with a known, in-range value for the selected spend metric, a runway that covers the task's completion horizon, and a quota row whose account membership matches the route. The intake selects `spendPressure` when published and legacy `spendPriority` otherwise. Devin and agy routes use their plan and catalog quota. Routes require the worker tool at a location its launch resolver searches. See dispatch profiles in `docs/configuration.md`.
- Class: intended.
- Seam: the eligibility hunks in `bin/fm-quota-axi-lib.sh` (including its optional minimum-version argument), `bin/fm-quota-choose.sh`, `bin/fm-dispatch-resolve.sh`, `bin/fm-procevent-quota.sh` (an unknown reading is an error), and `bin/fm-agy-lib.sh`, the installed-tool route gate and its launch-location table (`fm_control_harness_launch_candidates` and `fm_control_harness_executable` in `bin/fm-control-lib.sh`, the launch path in `bin/fm-cursor-lib.sh`, and `resolve_owned_harness_binary` in `bin/fm-spawn.sh`), the quota-array-dispatch skill and agy harness reference, the selected-metric report in `bin/fm-account-quota-lib.sh`, `docs/configuration.md`, and the catalog evidence in fork-only `docs/verification/runtime-backends-fork.md` (shared).
- Guard: `tests/fm-quota-choose.test.sh`; `tests/fm-dispatch-resolve.test.sh` runway, membership, plan-allowance, and installed-tool cases; `tests/fm-control.test.sh` `test_harness_executable_names`; `tests/fm-procevent-quota.test.sh`; `tests/fm-claude-account-quota.test.sh` and `tests/fm-codex-account-quota.test.sh` for declared-account reports; the opt-in live guards fork-only `tests/fm-quota-agy-catalog-live-e2e.test.sh` and `tests/fm-quota-devin-catalog-live-e2e.test.sh`.
- Upstream: excludes only a route whose runway is already exhausted, without the completion-horizon gate or account-membership matching, and has no Devin or agy plan quota.
  Its declared-account reporter prints legacy spendPriority only; the fork reports the same metric for all accounts and uses spendPressure when any account snapshot publishes it.

### pr-readiness-gate

- Intent: a pull request is presented as ready only when every check is green, the review settle window has passed, and unresolved bot review threads have been read, and a finished task whose PR was still pending is rechecked; `AGENTS.md` section 9 and the ship-landing skill.
- Class: intended.
- Seam: the readiness hunks in `bin/fm-pr-state.sh`, `bin/fm-pr-check.sh` (`--pending` and the `pr_pending` task-metadata field, which distinguish readiness follow-up from upstream's ready-PR degradation poll, preserve closed-PR terminal wakes in both modes, and preserve legacy readiness polling when absent; the scan uses `--pending` for GitHub), `bin/fm-pr-poll.sh` (`--validated-readiness`), `bin/fm-pr-lib.sh`, `bin/fm-branch-prompt.sh`, `bin/fm-branch-outcome.sh`, `bin/fm-teardown.sh`, and the watcher, the PR-specific closure marker in `bin/fm-park.sh`, the readiness line in `AGENTS.md`, the ship-landing skill, and the evidence in `docs/verification/supervision.md` (shared).
- Guard: `tests/fm-pr-state.test.sh` `test_bot_threads_and_settle`; `tests/fm-pr-check-security.test.sh` `test_finished_pr_readiness_followup`, `test_ready_registration_replaces_pending_poll_mode`, and `test_external_merge_transition_retires_only_terminal_poll`; `tests/fm-branch-supervision.test.sh`; `tests/fm-park.test.sh` covers closure after PR replacement.
- Upstream: treats green checks as ready without the bot-thread settle window or the pending recheck.

### away-spend-default

- Intent: an away posture with no stated spend cap allows 20 concurrent workers, or the live worker count when that is higher.
- Class: intended.
- Seam: `FM_AFK_CONTRACT_SPEND_DEFAULT` in `bin/fm-afk-contract.sh` (shared).
- Guard: `tests/fm-afk-contract.test.sh` default announcement case.
- Upstream: defaults to 4 concurrent workers, raised to the live count when higher; the fork keeps that floor rule and changes only the default.

### ci-pass-gate

- Intent: the branch ruleset requires one stable aggregate check, `ci-pass`, which passes only when every other CI job ran and succeeded, plus the separate PR text check; like the fork's publish-identity job, it honors upstream's push-run opt-out `FM_CI_SKIP_PUSH`, and it accepts the macOS job's skip only under upstream's `FM_CI_SKIP_MACOS` opt-out.
- Class: intended.
- Seam: the `ci-pass` job in `.github/workflows/ci.yml`, the required-contexts line in `CONTRIBUTING.md`, the gate sentence in `docs/fm-test-portable-shards.md`, and the fast-tier and gate cases in `tests/fm-ci-workflow.test.sh` (shared).
- Guard: `tests/fm-ci-workflow.test.sh` `test_ci_pass_needs_every_other_job` and `test_ci_pass_honors_the_macos_opt_out`.
- Upstream: has no aggregate gate job; each workflow job reports as its own check.

## Carried

### claude-add-dir-channel-trust

- Intent: a Claude ship or scout reaches its brief without an "Adding a new directory" startup question on Claude Code 2.1.326 and later; `docs/configuration.md` "Worker permission mode".
- Class: carried.
- Seam: the `--task-channels` option and its refusals in `bin/fm-claude-trust.sh`, the Claude trust call and task-channel resolution before it plus the Claude ship and scout arm of the `__PERMISSIONDIRS__` substitution in `bin/fm-spawn.sh`, the live-guard registration in `bin/fm-test-run.sh`, and the matching configuration, harness-adapter, verification, and timing documentation (shared); `tests/fm-claude-add-dir-trust-live.test.sh` with its fork whole-state arm.
- Guard: `test_task_channels_are_narrow_and_atomic` and `test_claude_spawn_pretrusts_its_worktree_and_reaches_the_brief` in `tests/fm-claude-trust.test.sh`; `test_worker_permission_modes` in `tests/fm-spawn-dispatch-profile.test.sh`; the default-on token-free `tests/fm-claude-add-dir-trust-live.test.sh`.
- Upstream: [upstream #8551](https://github.com/kunchenguid/firstmate/issues/8551) is open, and its open fix [upstream #8560](https://github.com/kunchenguid/firstmate/pull/8560) registers the same four channels; the fork ports it without that PR's secondmate inbox registration, keeps its own import-consent rules, and also drops the fork's whole-state and duplicate task-data Claude grant, because registered channels never cover their parent `state/`.
  Converge onto upstream's version once it lands, keeping the dropped Claude grant under [reviewed-worker-permissions](#reviewed-worker-permissions).

### kiro-worker-adapter

- Intent: direct interactive Kiro CLI crewmates and scouts; README "Direct Kiro workers".
- Class: carried.
- Seam: the fork-added `kiro` adapter hunks inside upstream's adapter layout in `bin/fm-agent-process-lib.sh`, `bin/fm-bootstrap.sh`, `bin/fm-busy-lib.sh`, `bin/fm-composer-lib.sh`, `bin/fm-control-lib.sh`, `bin/fm-control.sh`, `bin/fm-dispatch-resolve.sh`, `bin/fm-harness.sh`, `bin/fm-quota-axi-lib.sh`, `bin/fm-send.sh`, `bin/fm-spawn.sh`, `bin/fm-teardown.sh`, and `bin/fm-test-run.sh`, the verified-adapter enum in `AGENTS.md`, the harness-adapters router and common control reference, the per-task-home row in the operational-home-layout skill, and their configuration, architecture, tmux, trace, inventory, and runtime-backend documentation; `.agents/skills/harness-adapters/references/harness/kiro.md` and `docs/verification/kiro.md`, whose structure follows upstream's with the fork sections spliced in.
- Guard: `tests/fm-kiro-harness.test.sh` and opt-in `tests/fm-kiro-signals-live-e2e.test.sh`; Kiro cases in `tests/fm-busy-adapter-wiring.test.sh`, `tests/fm-composer-lib.test.sh`, `tests/fm-control.test.sh`, `tests/fm-bootstrap.test.sh`, and `tests/fm-dispatch-resolve.test.sh`.
- Upstream: ships its own direct Kiro adapter ([upstream #7979](https://github.com/kunchenguid/firstmate/pull/7979)) from the same proposal line, now the fork's base: its layout, ordering, naming, and docs are adopted, and it owns the shared V2 launch, hook generation, model and hook-path validation, and raw-launch gating.
  The fork keeps its own deltas because upstream lacks them: macOS `kiro-cli-chat` detection, native turn-marker cancellation recovery, the publish `preToolUse` hook, resource trimming that keeps instructions and skills without the inherited `README.md`, quota-axi `kiro` routing, control invalidation on interrupt, the `--no-interactive` prohibition, and the extended live guard that proves them.
  Converge the remaining hunks onto upstream once it provides those behaviors.

### claude-command-menu-composer

- Intent: a slash draft is proven only when the selected command in Claude's menu names that draft, because Enter runs the selected suggestion.
- Class: carried.
- Seam: the name-match condition at the end of `_fm_composer_bare_is_popup_selection` in `bin/fm-composer-lib.sh`, the bare-`/` case in `test_claude_slash_popup_marked_row_is_not_a_second_composer`, and the fork paragraph of the "Claude selected command menu below the composer" record in `docs/verification/runtime-backends.md` (shared).
- Guard: `test_selected_content_excludes_claude_command_menu` and `test_claude_slash_popup_marked_row_is_not_a_second_composer` in `tests/fm-composer-lib.test.sh`; the two selected-command cases in `tests/fm-backend-herdr.test.sh`.
- Upstream: [upstream #6695](https://github.com/kunchenguid/firstmate/pull/6695) demotes the menu's marked row to the slash draft above it, which the fork adopts in place of its own selector; upstream makes no name check, so a bare `/` or an abbreviated draft proves the typed text although Enter would run a different command.
  Drop the condition once upstream refuses a draft that differs from the selected command.

### devin-adapter-mechanics

- Intent: the fork's own Devin adapter alongside upstream's; converged onto upstream's private config writer and its common portable suite and live guard (the change that added `tests/fm-devin-fork-harness.test.sh`).
- Class: carried; the remaining fork mechanics are the SWE-2 Max default, preservation of the user's Claude configuration import choice, the full-frame composer selector, and legacy worktree-wiring cleanup.
- Seam: fork-only `bin/fm-devin-lib.sh`, `bin/fm-composer-devin-lib.sh`, and `tests/devin-live-helpers.sh`; the Devin launch and resolver calls in `bin/fm-spawn.sh`, the fork adaptations in `tests/fm-devin-harness.test.sh` and `tests/fm-devin-signals-live-e2e.test.sh`, and the Devin selector's source line and calls in `bin/fm-composer-lib.sh`.
- Guard: `tests/fm-devin-harness.test.sh`; `tests/fm-devin-fork-harness.test.sh`; `tests/fm-composer-devin.test.sh`; `tests/fm-control-relaunch-bindings.test.sh` (relaunch away from Devin retires only firstmate-owned wiring); the opt-in live guards `tests/fm-devin-signals-live-e2e.test.sh` and `tests/fm-devin-rate-limit-retry-live-e2e.test.sh`.
- Upstream: the fork uses upstream's executable resolver and `/quit` exit command; upstream otherwise uses its native default model, disables Claude configuration import, reads the composer through generic glyph rules, and recognizes only `esc twice`.
  Keep the stronger frame reader and both interrupt signals until upstream can classify the same cursorless and interrupted screens; retire legacy cleanup only when no supported task can retain the older worktree wiring.

### agy-adapter-mechanics

- Intent: native worker lifecycle hooks, physical directory grants, model-aware effort support, and exact styled Accept-edits, Auto and Plan composer placeholders with conservative unstyled ambiguity.
- Class: carried; these are functional additions to upstream's worker adapter.
- Seam: fork-only `bin/fm-agy-lib.sh`, the agy hint set and mode-cell footer in shared `bin/fm-composer-lib.sh`, the large fork diff in shared `tests/fm-agy-harness.test.sh`, and worker native-hook verification.
- Guard: `tests/fm-agy-harness.test.sh`; `tests/fm-composer-agy.test.sh` with `tests/fixtures/agy-composer/`; the opt-in `tests/fm-agy-signals-live-e2e.test.sh`.
- Upstream: the primary PreInvocation/background-command divergence is retired in favor of upstream SessionStart/Stop parking and autoarm routing, retaining supervisor permissions and secondmate-liveness recognition.
  Worker hooks, directory grants and effort mappings remain carried; primary transport validation is recorded in [runtime verification](verification/runtime-backends-fork.md#primary-and-secondmate-supervision).
  Drop each remaining seam when upstream supports its behavior, keeping the separately intended `agy-permission-posture` entry.

### worktree-leases

- Intent: preserve each task's checkout across process death through a durable Treehouse lease and per-task receipt.
- Class: carried; replacing this ownership model would require equivalent checkout preservation and recovery proof.
- Seam: fork-only `bin/fm-worktree-claims-lib.sh`, plus its shared callers, including spawn lease receipts and prelaunch rollback in `bin/fm-spawn.sh`, records-only stale-claim retirement in `bin/fm-teardown.sh`, and the lease fakes and per-spawn slots that upstream adapter suites such as `tests/fm-commandcode-harness.test.sh` and `tests/fm-polytoken-harness.test.sh` need.
- Guard: fork-only `tests/fm-control-relaunch-bindings.test.sh` (a relaunch reuses its own claim and refuses another task's); `tests/fm-spawn-prelaunch-lease-return.test.sh`; `tests/fm-spawn-prelaunch-rollback.test.sh`; `tests/fm-polytoken-harness.test.sh` lease compatibility cases; `tests/fm-teardown-endpoint-safety.test.sh` recorded-branch and stale-claim cases.
- Upstream: binds slot-owner claims to process lifetimes, permitting clean slots to be reused after their owner dies; the durable lease instead protects a task's existing checkout until explicit guarded return.
  Upstream #6213 permits records-only retirement when a slot claim names another task; the fork requires independent landed, endpoint, recorded-branch and current-owner proof, and refuses a lease held by another holder.
  Generic prelaunch rollback returns a provably unstarted clean lease; post-launch adapter cleanup otherwise follows upstream and retains unresolved lease receipts for explicit recovery.
  Upstream's Herdr-only lease that starts the pane's top-level shell in the copy ([upstream #8052](https://github.com/kunchenguid/firstmate/pull/8052)) is taken in adapted form: rather than leasing after endpoint creation, a fresh Herdr spawn uses the fork's durable receipt lease before endpoint creation and creates the pane directly in that copy.
  The opt-in Herdr Core terminal retention follows the same pre-endpoint receipt path so a kept terminal restarts directly in its leased copy.
  An uncertain terminal close retains the lease and receipt for recovery.
  `test_kept_hc_lease_after_failed_dispatch` in `tests/fm-backlog-atomicity.test.sh` checks prelaunch return on confirmed absence, lease and receipt retention when the terminal cannot be read, and commit preservation after a failed dispatch.
  Terminals without restart retention keep the child-shell launch boundary.
  Its suite `tests/fm-spawn-herdr-lease.test.sh` is carried in adapted form because it pins this restart-critical top-level-shell entry, with added cases for the fork's receipt rollback contract; the slow-entry tolerance and single cd resend in `spawn_assert_agent_worktree` (upstream #8139) are kept.
  The secondmate pool root applies to the same durable acquire and resolves existing ancestors to keep newly created pools outside the home.
  A nonempty retired-home pool is retained because it can contain an unpublished lease receipt's worktree.
  `tests/fm-spawn-secondmate-pool.test.sh` guards local and remote selection with the fork lease protocol, and `tests/fm-teardown.test.sh` guards retention and sibling isolation.

### claude-trust-escape

- Intent: decline Claude's external-import prompt correctly.
- Class: carried.
- Seam: `bin/fm-claude-trust.sh` (shared).
- Guard: `tests/fm-claude-trust.test.sh`.
- Upstream: refuses on an Escape dismissal; drop once upstream adopts the fork's rule.

### pr-poll-identity

- Intent: inode-only identity where upstream admits a gap.
- Class: carried.
- Seam: PR poll identity in `bin/fm-pr-lib.sh` and `bin/fm-watch.sh` (shared); a small remainder after the last integration took upstream's stricter rule elsewhere.
- Guard: `tests/fm-pr-check-security.test.sh` exercises poll identity across device renumbering and replacement.
- Upstream: drop once upstream closes the gap.

### doorbell-stranded-enter

- Intent: recover a stranded steering doorbell.
- Class: carried.
- Seam: steering doorbell delivery in `bin/fm-send.sh`, `bin/fm-task-inbox-lib.sh`, `bin/fm-remote-secondmate-control.sh`, `bin/fm-watch.sh`, and `bin/fm-composer-lib.sh` (shared).
- Guard: `tests/fm-task-inbox.test.sh` stranded, exact-row, provenance and retry cases; `tests/fm-send-inbox.test.sh` stranded-delivery cases.
- Upstream: merged #5374 supersedes #4485, but its whitespace-compacting match is broader than the fork's exact owned-doorbell match.
  The native and recorded busy-state check applies only after the fork's provenance marker and before its exact-row match.
  Keep the stricter match and bounded retry until upstream preserves user drafts and the same provenance checks; a blank or unreadable composer alone is not proof that an owned doorbell remains there.

### tmux-presence

- Intent: tri-state tmux endpoint presence (present, missing, unreadable) for recovery, spawn, and teardown, plus immutable window identity, over upstream's exact window inventory.
- Class: carried.
- Seam: `fm_backend_tmux_target_presence` and its consumers in the tmux backend, `bin/fm-backend.sh`, and `bin/fm-crew-state.sh`, plus immutable window identity recorded by `bin/fm-spawn.sh` and checked before endpoint cleanup in `bin/fm-teardown.sh` (shared).
- Guard: `tests/fm-backend-tmux-smoke.test.sh`; `tests/fm-tmux-agent-liveness.test.sh` exact inventory cases; `tests/fm-teardown.test.sh` missing and replaced window cases.
- Upstream: ships exact-membership `fm_backend_tmux_target_exists`, including the rule that a pane suffix splits only from a window index, which the fork takes as its boolean probe; drop the remainder once upstream distinguishes an unreadable inventory from a missing endpoint and binds cleanup to window ids.

### rehold-reason

- Intent: preserve a captain-hold reason on re-hold, including trailing newlines, newline-only reasons and quoted metadata.
- Class: carried.
- Seam: `bin/fm-captain-hold.sh` (shared).
- Guard: fork-only `tests/fm-captain-hold-rehold.test.sh`.
- Upstream: encodes hold reasons so punctuation and line breaks survive and validates their origin, but does not archive superseded reasons; the fork keeps archival preservation around those upstream operations.
  It also publishes an origin only after the backend hold succeeds, so a refused origin write leaves the supersession record in place because the replacement really happened.

### stow-audit

- Intent: stow-pass before-state snapshot and verification.
- Class: carried.
- Seam: `bin/fm-stow-audit.sh` and the stow skill.
- Guard: fork-only `tests/fm-stow-audit.test.sh`.
- Upstream: not upstream.

### claude-stop-fixes

- Intent: Claude StopFailure recovery, auto-arm timeout, away-digest integrity, a dropped Enter on spawn, and recovery of an away digest left in the primary's composer.
- Class: carried.
- Seam: `bin/fm-claude-stop-autoarm.sh`, `bin/fm-wake-lib.sh`, `bin/fm-watch-arm.sh`, `bin/fm-supervise-daemon.sh`, `bin/fm-afk-launch.sh`, `bin/fm-afk-start.sh`, `bin/fm-tmux-lib.sh`, `bin/fm-composer-lib.sh`, `bin/backends/tmux.sh`, `bin/fm-spawn.sh`, `bin/fm-test-run.sh`, and the `StopFailure` hook registration in `.claude/settings.json`, limited to the hunks those PRs added (shared).
- Guard: `tests/fm-claude-stop-autoarm.test.sh`; `tests/fm-turnend-guard.test.sh`; `tests/fm-watch-arm.test.sh`; `tests/fm-daemon.test.sh`; `tests/fm-afk-launch.test.sh`; `tests/fm-backend-tmux-smoke.test.sh`; `tests/fm-tmux-submit-busy.test.sh`; `tests/fm-control-relaunch.test.sh`; `tests/fm-afk-owned-digest-recovery.test.sh`; the opt-in live guards `tests/fm-claude-stopfailure-live-e2e.test.sh` and `tests/fm-afk-claude-long-digest-live-e2e.test.sh`.
- Upstream: delivers every away escalation to a Claude Code primary as a record-backed doorbell (upstream #5664), which the fork takes without an additional digest-pointer file; only typed-envelope carriers retain the fork's 480-character pointer threshold.
  The Claude live guard verifies complete record-backed payload delivery; upstream's separate 8 KiB digest cap (upstream #5554) remains unapplied to typed-envelope carriers.
  Upstream's Claude session identity is an optional input alongside the fork's StopFailure outcome and claim token.
  The upstream lost-hand-back notice is retained; the fork resets its failure episode only after a rewake commits, so a failed hand-back keeps the once-per-episode notice.
  The fork takes upstream's second attended-alarm writer and reasoned suppressed continuations, but an actionable close still rewakes after an alarm and ends that episode where upstream suppresses it, so a real wake is never swallowed by a leftover alarm.
  Upstream now registers the same script under `StopFailure` and paces error-ended continuations ([upstream #8134](https://github.com/kunchenguid/firstmate/pull/8134)); the fork's registration passes `--stop-failure`, whose single recovery turn after the limit reset or a bounded backoff owns that edge, and upstream's pacing covers only a payload delivered without that flag.

### away-inject-delivery-proof

- Intent: count an away digest delivered only on positive proof, own it before typing it on tmux and herdr, read a named Claude session's composer, clear it when away mode ends, and repeat a delivery wedge as the return output's last line, because a digest that only looked submitted can stall away mode indefinitely; upstream issue https://github.com/kunchenguid/firstmate/issues/6034.
  Pane captures saved for a failed submit are pruned to the newest 50 and any older than seven days without waiting for another failure.
  The newest capture stays while the owned-digest record still exists.
- Class: carried.
- Seam: `fm_tmux_proven_submit` in `bin/fm-tmux-lib.sh`; the titled-rule reader and the shared owned-input submit and clear loops in `bin/fm-composer-lib.sh`; `fm_backend_herdr_composer_owned_input` in `bin/backends/herdr.sh`; the tmux and herdr submit, owned-record, and exit-cleanup hunks in `bin/fm-supervise-daemon.sh`, including `prune_submit_failure_captures` and its housekeeping, startup, and shutdown calls; the fresh-away call in `bin/fm-afk-start.sh`; the opened marker in `bin/fm-operational-input.sh`; the owned-text cleanup, capture-retention call, and wedge tail in `bin/fm-afk-return.sh`; the afk skill's return and submit-model text; the family registration in `bin/fm-test-run.sh` and exclusions in `bin/fm-test-isolation-proof.sh`; fork-only `tests/named-claude-composer-fixture.py`; and the turn footer in `tests/wake-helpers.sh`'s fake tmux (shared).
- Guard: fork-only `tests/fm-afk-inject-delivery-proof.test.sh`; `tests/fm-afk-owned-digest-recovery.test.sh`; `tests/fm-afk-inject-titled-composer.test.sh`; the separately gated `tests/fm-afk-inject-titled-composer-herdr-e2e.test.sh`; `tests/fm-afk-inject-e2e.test.sh`; `tests/fm-afk-return.test.sh`; the capture-retention cases in `tests/fm-daemon.test.sh`; the named-session checks in `tests/fm-composer-matrix-live-e2e.test.sh`.
- Upstream: counts a composer that reads empty after Enter as delivered and has no owned-text recovery; drop once upstream fixes issue 6034 equivalently.
  Upstream has no submit-failure pane captures, so this retention goes away with the owned-input recovery it belongs to.
  Its titled-rule fallback requires an eight-dash prefix and an ASCII title, so the fork retains its broader named-session reader and takes its width check and grey slash-command fix while preserving the optional row separator used by owned-input recovery.

### markless-op-header

- Intent: port of upstream #5149.
- Class: carried.
- Seam: `bin/fm-operational-input.sh` and its Calm consumers `.claude/mods/firstmate-calm/lib/fm-operational-input.ts` and `.pi/extensions/lib/fm-operational-input.ts`, the mark-less branch of `message_is_injection` in `bin/fm-supervise-daemon.sh`, with its cases in `.claude/mods/firstmate-calm/tests/calm.test.ts` and the away-mode step of `tests/fm-calm-claude-mod-live-e2e.test.sh` (shared).
- Guard: `tests/fm-operational-input.test.sh`; `tests/fm-calm-claude-mod.test.sh`; `tests/fm-calm-pi-extension.test.sh`.
- Upstream: does not parse the mark-less header; it delivers Claude-bound operational input as a record-backed doorbell (upstream #5664), which the fork also takes, so drop this entry once no fork path types an envelope into Claude Code.

### away-watchdog

- Intent: a detached watchdog outside tmux reports a lost fleet tmux server or a stopped away watcher; README "Away watchdog outside tmux".
- Class: carried.
- Seam: fork-only `bin/fm-afk-sentinel.sh`, plus its start and stop call sites in `bin/fm-afk-launch.sh`, its gap lines and marker cleanup in `bin/fm-afk-return.sh`, its row in `docs/scripts.md`, its trigger in `docs/wedge-alarm.md`, and its family entry in `bin/fm-test-run.sh` (shared).
- Guard: fork-only `tests/fm-afk-sentinel.test.sh`; `tests/fm-afk-return.test.sh` `test_return_brief_reports_away_watchdog_findings`.
- Upstream: has no watchdog outside the fleet's tmux server, and its supervision host, on by default for Claude primaries under upstream #6124, shares that failure domain; drop once upstream reports a lost fleet server equivalently.

### worker-tmux-isolation

- Intent: a ship or scout worker's tmux commands reach a private per-task server, never the fleet server hosting its pane; docs/tmux-backend.md "Worker isolation from the fleet server".
- Class: carried.
- Seam: fork-only `bin/fm-private-tmux-lib.sh` and its row in `docs/scripts.md`, plus the private-directory hunks in `bin/fm-spawn.sh`, `bin/fm-teardown.sh`, and `bin/fm-test-run.sh`, the worker tmux rule in `bin/fm-brief.sh`, and the private-socket shim in `tests/fm-afk-launch.test.sh` (shared).
- Guard: fork-only `tests/fm-worker-tmux-isolation.test.sh`; `tests/fm-test-run.test.sh` `test_unretired_private_tmux_directory_fails_the_run`; `tests/fm-backlog-atomicity.test.sh` `test_dispatch_leaves_no_record_when_the_transition_fails`; `tests/fm-backend-orca.test.sh` `test_spawn_orca_recovery_record_keeps_the_private_tmux_directory`; `tests/fm-control-relaunch.test.sh` `test_relaunch_keeps_the_private_tmux_directory`.
- Upstream: workers inherit the fleet pane's `TMUX`, so a bare `tmux kill-server` stops the fleet; not upstream, and a candidate contribution that would retire this entry.

### claude-desktop-identity

- Intent: a firstmate primary started from the Claude desktop app identifies its own harness and can take the session lock.
- Class: carried.
- Seam: fork-only `bin/fm-claude-lib.sh` and `tests/fm-claude-desktop-identity-live-e2e.test.sh`, plus its call sites in `fm_harness_process_matches` in `bin/fm-session-lock-lib.sh` and `harness_process_verdict` in `bin/fm-harness.sh`, its sibling entries in `bin/fm-backend.sh`, its family and weight entries in `bin/fm-test-run.sh`, its evidence in `docs/verification/runtime-backends.md`, and the fixture copies in suites that source those scripts (shared).
- Guard: `tests/fm-session-lock-ancestry.test.sh` desktop cases; `tests/fm-harness-precedence.test.sh` `test_desktop_app_session_resolves_claude`; the default-on live guard `tests/fm-claude-desktop-identity-live-e2e.test.sh`.
- Upstream: does not recognize the desktop app's version-named session executable, so a desktop-app session starts read-only; drop once upstream identifies it equivalently.
  The shared backend loader uses upstream's positional-parameter iteration for zsh compatibility, retaining only the fork's additional Claude helper in that list.

### devin-rate-limit-retry

- Intent: preserve supervised worker progress across a recoverable provider limit, first for Devin and then for any worker through a generic bounded retry.
- Class: carried.
- Seam: fork-only `bin/fm-devin-rate-limit-retry.sh` and its calls in `bin/fm-devin-lib.sh`, fork-only `bin/fm-rate-limit-retry.sh`, the fire-and-forget retry send for ships and scouts in `bin/fm-send.sh`, the provider-limit step in the stuck-crewmate-recovery skill, and runner registration in `bin/fm-test-run.sh` (shared).
- Guard: `tests/fm-devin-rate-limit-retry.test.sh`; fork-only `tests/fm-rate-limit-retry.test.sh`; the retry cases in `tests/fm-send-inbox.test.sh`; `tests/fm-devin-rate-limit-retry-live-e2e.test.sh`.
- Upstream: no equivalent retry owner; drop when the same bounded recovery is available.

### supervisor-park

- Intent: a stopped worker that cannot declare its own bounded wait gets one supervisor operation that writes the pause and retires only the named steering records, without treating that retirement as the worker having read them.
- Class: carried.
- Seam: fork-only `bin/fm-supervisor-park.sh`, the compatibility dispatch in `bin/fm-park.sh`, the `retired/` inbox disposition in `bin/fm-task-inbox-lib.sh`, the no-ring notices in `bin/fm-send.sh` and `bin/fm-remote-secondmate-control.sh`, the retired snapshot in `bin/fm-procevent.sh`, the bounded-pause hold in `bin/fm-secondmate-liveness-lib.sh`, the supervisor-park step in the stuck-crewmate-recovery skill, and the rows in `docs/scripts.md` and `docs/agent-control.md` (shared).
- Guard: fork-only `tests/fm-supervisor-park.test.sh`; the bounded-pause cases in `tests/fm-secondmate-liveness.test.sh`.
- Upstream parks review-ready ship lanes using separate subcommands with forge and worktree checks; it does not record a supervisor-declared bounded wait or retire named steering records.
  Drop when upstream records the same bounded park and named retirement.

### quota-provider-scope

- Intent: each home can restrict quota and authentication discovery to its configured providers; `docs/configuration.md` "Quota provider scope".
- Class: carried.
- Seam: fork-only `bin/fm-quota-read.sh`, its callers in `bin/fm-dispatch-resolve.sh` and `bin/fm-procevent-quota.sh`, the provider-scope configuration section, the quota read instructions in `.agents/skills/quota-array-dispatch/SKILL.md` and `.agents/skills/harness-adapters/references/common/model-and-effort.md`, and its guard selection in `bin/fm-test-run.sh`.
- Guard: `tests/fm-dispatch-resolve.test.sh`; `tests/fm-procevent-quota.test.sh`; `tests/fm-quota-array-dispatch-live-e2e.test.sh`.
- Upstream: reads the quota tool directly without this home-specific scope; drop when it offers equivalent validated scope propagation.

### contribution-forget

- Intent: stop tracking a publication only after active links are retired, retaining a recoverable audit.
- Class: carried.
- Seam: the `forget` command and record-size guard in `bin/fm-contributions.sh`, forgotten-record validation and active-owner projection in `bin/fm-contributions.jq`, and their reference lines in `docs/architecture.md` and `docs/scripts.md`.
- Guard: `tests/fm-contributions.test.sh` forget, active-link and record-size cases.
- Upstream: has no equivalent audited removal; drop once it preserves the same evidence and active-link guards.

### contribution-poll-history

- Intent: an invalid owner id on a settled contribution still reports its diagnostic although settled history needs no record read.
- Class: carried.
- Seam: the `settled` branch of the owner classification loop in `poll` in `bin/fm-contributions.sh` (shared).
- Guard: `tests/fm-contributions.test.sh` `test_settled_invalid_owner_keeps_diagnostic`, with `test_settled_history_uses_bounded_local_reads` and `test_settled_history_keeps_first_matching_record` pinning the adopted batching.
- Upstream: classifies every owner in one history read ([upstream #8023](https://github.com/kunchenguid/firstmate/pull/8023)), which the fork adopts in place of its own batching, but skips settled owners silently; drop once upstream reports an invalid settled owner.

### codex-catalog-effort

- Intent: derive Codex maximum-effort support, and a direct Codex profile's `ultra` effort, from the installed model catalog while preserving the fallback for unavailable catalogs.
- Class: carried.
- Seam: fork-only `bin/fm-codex-catalog-lib.sh`, plus `effort_flag_for_harness` in `bin/fm-spawn.sh`, the Codex maximum-effort validation in `bin/fm-bootstrap.sh` and `bin/fm-dispatch-resolve.sh`, its row in `docs/scripts.md`, and the effort row in `.agents/skills/harness-adapters/references/harness/codex.md` (shared).
- Guard: `tests/fm-spawn-dispatch-profile.test.sh` catalog-supported, unsupported and unavailable-catalog cases.
- Upstream: permits maximum effort only for its fixed model name; drop when equivalent catalog capability checks land.

### muse-native-max-effort

- Intent: Firstmate's `max` effort launches Muse Code's native `max`, only on Muse 1.4.6 or newer whose local model catalog advertises max for the selected or default model, and refuses before endpoint creation otherwise; explicit `ultra` stays refused.
- Class: carried.
- Seam: the Muse effort mapping, version gate, and catalog gate in `effort_flag_for_harness` and its Muse helpers in `bin/fm-spawn.sh`, and the effort row in `.agents/skills/harness-adapters/references/harness/muse.md` (shared).
- Guard: `tests/fm-muse-harness.test.sh` `test_spawn_maps_effort_and_model`.
- Upstream: maps `max` onto Muse `ultra` from the 0.1.0 vocabulary with no version or catalog gate; drop when upstream adopts the native `max` mapping with equivalent gates.

### raw-launch-verbatim

- Intent: explicit raw commands for harnesses other than OMP avoid adapter probing, template substitutions, ready gates and hook wiring while retaining generic task isolation.
- Class: carried.
- Seam: `RAW_LAUNCH` guards around adapter resolution, model checks, busy wiring, template substitutions and post-launch readiness in `bin/fm-spawn.sh`.
- Guard: `tests/fm-spawn-dispatch-profile.test.sh` raw-adapter and literal-placeholder cases.
- Upstream: OMP launch, validation, and profile selection follow upstream; the remaining harnesses retain the raw-command boundary and can converge when upstream preserves the same command and wiring boundaries.

### launch-submit-proof

- Intent: confirm shell launch execution and preserve a relaunch that starts after a reported launch failure.
- Class: carried.
- Seam: owned shell-line submission and readiness in `bin/fm-tmux-lib.sh`, `bin/backends/tmux.sh`, `bin/fm-composer-lib.sh`, and `bin/fm-spawn.sh`, plus late-start confirmation in `bin/fm-control.sh`.
- Guard: `tests/fm-tmux-submit-busy.test.sh`; `tests/fm-backend-tmux-smoke.test.sh`; `tests/fm-control-relaunch.test.sh`.
- Upstream: does not prove these shell submissions or complete the same late-start transaction; drop once equivalent.

### remote-inheritance-batch

- Intent: converge all declared inherited material in one remote job while retaining per-item validation and partial-failure recovery.
- Class: carried.
- Seam: batch framing and complete-declaration validation in `bin/fm-config-inherit-lib.sh`, snapshot staging in `bin/fm-remote-inherit-push.sh`, batch dispatch through the existing item receiver in `bin/fm-remote-inherit.sh`, and partial-change reread nudges in `bin/fm-config-push.sh` and `bin/fm-bootstrap.sh`, sent as soon as a change is seen while upstream's write-ahead marker stays owed until a push converges; remote-job polling uses upstream defaults.
- Guard: `tests/fm-shared-captain-inheritance.test.sh` batch byte, failure, quarantine, generation and topology cases; `tests/fm-remote-secondmate-lifecycle-e2e.test.sh` one-job transfer, partial-change reread, and watcher recovery with its unchanged bound; `tests/fm-bootstrap-network-parallel.test.sh` one-job, sibling-continuation, and owed-reread cases against a batch-aware fake.
- Upstream: stages one remote job per inherited item, up to `FM_REMOTE_INHERIT_PUSH_JOBS` at a time; drop once equivalent batching preserves these convergence guarantees.

### isolated-test-cleanup

- Intent: fixture cleanup and lab commands remain confined to their owned temporary roots and explicit tmux sockets.
- Class: carried.
- Seam: fork-only `tests/tmproot-guard.sh`, the fixture lifecycle changes in `tests/lib.sh` and its test cleanup callers, plus the explicit-socket path in `bin/fm-live-lab.sh` and its contract in `bin/fm-lab-home.sh`.
- Guard: `tests/fm-test-fixture-cleanup.test.sh`; `tests/fm-live-lab.test.sh`.
- Upstream: lacks the same fixture-root guard and missing-directory socket protection; drop once equivalent.

### checkpoint-portable-timeout

- Intent: a foreground checkpoint preserves its deadline status and watcher cleanup independently of the timeout executable selected by PATH.
- Class: carried.
- Seam: Perl-first bounded execution, signal disposition, process-group isolation, cancellation forwarding and child-status handling in `bin/fm-watch-checkpoint.sh`, with their regression cases in `tests/fm-watch-checkpoint.test.sh` (shared).
- Guard: `tests/fm-watch-checkpoint.test.sh`; `tests/fm-fleet-ledger.test.sh`; `tests/fm-contributions.test.sh`.
- Upstream: prefers PATH's timeout executable and its Perl fallback lacks equivalent signal and process-group handling; drop once upstream preserves the same deadline, cancellation, cleanup and child-signal contracts.

### herdr-server-stdio

- Intent: a detached Herdr server does not retain a remote caller's output descriptors through a waiting shell wrapper.
- Class: carried.
- Seam: the exec handoff from the background subshell in `fm_backend_herdr_session_leader` in `bin/backends/herdr.sh`.
- Guard: `tests/fm-backend-herdr.test.sh`.
- Upstream: starts a new session with setsid or Perl and redirects the three standard descriptors, but retains a background shell wrapper that can hold other inherited descriptors.
  The fork takes session leadership and keeps the exec handoff, including the fallback without either tool.

### pr-poll-metadata

- Intent: unrelated well-formed task metadata does not invalidate a PR poll, and poll mismatch diagnostics identify registration drift.
- Class: carried.
- Seam: `fm_pr_metadata_identity_parse` in `bin/fm-pr-lib.sh` and the registration-mismatch wake wording in `bin/fm-watch.sh`.
- Guard: `tests/fm-pr-check-security.test.sh`.
- Upstream: accepts a fixed list of trailing metadata keys and groups mismatched polls with unauthenticated checks; drop once equivalent.

### pr-repository-binding

- Intent: record a reported pull request only when its repository is the task project's forge origin or an explicitly declared contribution target, so a reachable commit on another repository is not armed.
- Class: carried.
- Seam: repository binding in `bin/fm-pr-check.sh` (shared); `docs/architecture.md`, `docs/scripts.md`, and `docs/configuration.md` name it.
- Guard: `tests/fm-pr-check-security.test.sh` `test_pr_repository_is_bound_to_the_task`; the bounded refresh fixture uses an origin that matches the reported PR.
- Upstream: records any canonical URL whose commit is reachable; drop once upstream refuses a mismatched repository before recording.

### remote-job-ownership

- Intent: a remote job lane verifies its serving owner before claiming, while running, and before publishing a result, so a superseded worker stops its own work, and the start path reuses a verified live owner that is still initializing.
- Class: carried.
- Seam: lane ownership checks and the guarded state commit in `bin/fm-remote-job-worker.sh` and `bin/fm-remote-job-lib.sh` (shared).
- Guard: `tests/fm-remote-job.test.sh` delayed-lane, active-lane, and result-publication ownership cases; the unset-login-identity fixture passes the same owner proof.
- Upstream: checks serving ownership at heartbeat (upstream #6431) but its lanes do not verify their serving owner; drop once lanes stop on ownership loss equivalently.

### herdr-submit-diagnostics

- Intent: a Herdr exit or submit that fails reports which stage failed, without logging the typed input, through the control error, its journal, and a remote restart.
- Class: carried.
- Seam: the submit-diagnostic hunks in `bin/backends/herdr.sh` and `bin/fm-control.sh`, and their line in `docs/herdr-backend.md` and evidence in `docs/verification/runtime-backends.md` (shared).
- Guard: `tests/fm-backend-herdr.test.sh` `test_send_text_submit_failure_diagnostics` and `test_send_text_submit_diagnostics_reset_and_preserve_separator_payload`; `tests/fm-control-relaunch.test.sh` `test_herdr_exit_failure_diagnostics_reach_error_and_journal`; `tests/fm-secondmate-restart.test.sh` `test_remote_restart_preserves_exit_send_diagnostics`.
- Upstream: does not report which submit stage failed; a candidate contribution.

### herdr-finished-focus-lease

- Intent: cleaning up a finished Herdr task keeps an attached viewer's focus only for a bounded lease instead of indefinitely.
- Class: carried.
- Seam: the focus-lease hunks in `bin/backends/herdr.sh` and `bin/fm-teardown.sh`, their section in `docs/herdr-backend.md`, and evidence in `docs/verification/runtime-backends.md` (shared).
- Guard: `tests/fm-backend-herdr.test.sh` `test_finished_task_focus_lease_*` cases; `tests/fm-teardown.test.sh` `test_herdr_projection_teardown_bounds_finished_task_focus`; live, `tests/fm-herdr-attached-viewer-live-e2e.test.sh`.
- Upstream: has no finished-task focus lease; drop once an equivalent bound lands.

### watcher-takeover-bound

- Intent: a supervision host taking over from a slow watcher waits the watcher's full stop allowance, so recovery does not loop.
- Class: carried.
- Seam: the takeover wait in `take_over_cycle` in `bin/fm-watch-arm.sh`, its note in `docs/watcher-continuity.md`, and evidence in `docs/verification/supervision.md` (shared).
- Guard: `tests/fm-supervision-host-fork.test.sh` `test_host_takeover_waits_full_stop_bound` and its decimal and prefixed-receipt variants.
- Upstream: waits five seconds after TERM before a plain attach, losing the handover snapshot on a slow exit; drop once its takeover honors the full stop allowance.

### watcher-meta-index-cost

- Intent: validate indexed watcher lookups with one ordered pass over the earlier metadata paths while retaining freshness checks.
- Class: carried.
- Seam: the ordered path comparison in `fm_backend_meta_index_lookup` in `bin/fm-backend.sh` (shared).
- Guard: `tests/fm-watch-meta-index.test.sh` covers first-match ordering, changed prefixes, and same-tick creates.
- Upstream: searches the full captured path list for each earlier file. Drop the fork fix once upstream bounds each validation to a single pass.

### scout-readonly-cleanup

- Intent: a scratch scout copy whose work made directories read-only is restored to owner write before return, never across another device, so it can be cleaned; a ship with unlanded read-only content is refused.
- Class: carried.
- Seam: `prepare_scout_scratch_for_return` and its call in `bin/fm-teardown.sh` (shared), which runs before upstream's scratch scrub.
- Guard: fork-only `tests/fm-teardown-scout-readonly.test.sh`.
- Upstream: scrubs a scratch copy with `git clean` (upstream #5843), which cannot remove a read-only tree; drop once upstream restores write first.

### codex-double-chevron

- Intent: Codex 0.160's `»` live composer prompt reads as empty only when it holds no input; it counts only in the first column, so Command Code's indented `» permission bypass on` footer is never a composer.
- Class: carried.
- Seam: the Codex prompt glyphs in `bin/fm-composer-lib.sh` (shared).
- Guard: `tests/fm-composer-lib.test.sh` `test_matrix_codex_double_chevron`; the separated-shape cases in `tests/fm-commandcode-harness.test.sh`.
- Upstream: does not recognize `»`; drop once it does.

### codex-composer-extraction

- Intent: distinguish animation and ghost decoration from draft text while preserving exact composer text for owned-input recovery.
- Class: carried; the original busy-animation motivation is superseded, but the extraction behavior remains independently necessary.
- Seam: animation, painted-braille, and ghost extraction in `bin/fm-composer-lib.sh`; `tests/fixtures/codex-animation/`; the prepared-lab animation mode in `tests/fm-composer-matrix-live-e2e.test.sh` and the same reader assertions in `tests/fm-backend-zellij.test.sh`.
- Guard: `tests/fm-composer-ghost.test.sh`; `tests/fm-composer-lib.test.sh` animation and painted-braille cases.
- Upstream: replaced #4297 with #4532; retire these extraction seams only when its reader preserves draft characters and excludes decoration in the same cases.

### ci-normal-tier-timeout

- Intent: the shared normal CI tier is 35 minutes so portable behavior jobs finish when several pull requests run CI at once.
- Class: carried.
- Seam: normal-tier `timeout-minutes` in `.github/workflows/ci.yml`, the normal-tier assertion in `tests/fm-ci-workflow.test.sh`, the Timeouts section in `docs/fm-test-portable-shards.md`, and the changed-path per-script bound comment in `bin/fm-test-run.sh` (shared).
- Guard: `tests/fm-ci-workflow.test.sh` `test_normal_tier_shares_one_budget`.
- Upstream: keeps the shared normal tier at 30 minutes.
  A hung lint, behavior, macOS, or publish-identity job runs five minutes longer before the tripwire fires.
  Completed behavior jobs have reached about 30 minutes, and the 30-minute tripwire cancels the ones that run longer; 35 restores five minutes above that completion.
  Drop this once upstream's normal tier is at least 35 minutes.

### ci-shard-split

- Intent: retain fork regression suites within the upstream fifteen-minute serial packing target, preserve lint coverage for file-type changes, and keep timing warnings advisory.
- Class: carried.
- Seam: the serial matrix in `.github/workflows/ci.yml`, fork weights in `tests/fm-test-ci-timings.tsv`, strict partition validation and type-change detection in `bin/fm-lint.sh`, the independent timing reads in `bin/fm-ci-budget-warn.sh`, the fork capture/repro selection and stock Bash serial selection in `bin/fm-test-run.sh`, and `docs/fm-test-portable-shards.md` (shared); upstream split suites share `tests/supervision-host-helpers.sh` and `tests/watch-triage-helpers.sh`, with fork-only cases in `tests/fm-supervision-host-fork.test.sh` and `tests/fm-watch-triage-fork.test.sh`.
- Guard: `tests/fm-test-run.test.sh` shard cases; `tests/fm-lint.test.sh` partition cases; `tests/fm-ci-workflow.test.sh` matrix and packing cases.
- Upstream: uses nineteen serial shards; the combined fork weights require twenty-one under the same target.
  Four lint partitions, changed-file lint with full-source fallbacks, duration-balanced parallel lanes, and upstream's captain-hold and watcher splits are taken.
  Drop the matrix difference if refreshed fork measurements fit the upstream count and the lint parser difference once its validation is equivalent.

### pi-saved-trust-denial

- Intent: a seeded Pi secondmate launch preserves a saved project-trust denial instead of overriding it with `--approve`.
- Class: carried.
- Seam: `pi_seeded_home_trust_allows_approve` and its selected trust-store launch environment in `bin/fm-spawn.sh`, plus the corresponding Pi trust evidence in `docs/verification/runtime-backends.md` (shared).
- Guard: `tests/fm-spawn-dispatch-profile.test.sh` seeded-home trust cases; live, `tests/fm-pi-seeded-home-trust-live-e2e.test.sh`.
- Upstream: approves a seeded secondmate home without reading its saved denial; drop once its launch preserves the same trust decision.

### wedge-channel-diagnostics

- Intent: a failed configured wedge-alarm channel reports a bounded redacted reason and falls back to the platform notification when every configured channel fails.
- Class: carried.
- Seam: `wedge_alarm_via_command`, `wedge_alarm_notify`, their failure helpers and marker projection in `bin/fm-supervise-daemon.sh` (shared).
- Guard: `tests/fm-daemon.test.sh` command-channel failure, working-channel and fallback cases.
- Upstream: logs an exit code and does not project the channel failure or try the same fallback; drop once equivalent diagnostics and fallback land.

### teardown-restore-status

- Intent: failed process-event restoration remains distinguishable from a completed teardown that lost its returned pool slot.
- Class: carried.
- Seam: `TEARDOWN_PROCEVENT_RESTORE_FAILED=5` and its exit-status header in `bin/fm-teardown.sh` (shared).
- Guard: `tests/fm-secondmate-safety.test.sh` direct and recursive restoration-failure cases.
- Upstream: uses status 4 for both outcomes; drop once it provides distinct statuses through recursive teardown.

### captain-answer-wake

- Intent: a keyed captain answer or reconcile request, from chat, a board, or an external deck, wakes the home that owns the call so firstmate acts on it without waiting for its next look.
- Class: carried; a port of the wake half of a third-party Firstmate fork's commits `3c7447704b9ef38757fdd210b4312d6e5a226d88` and `a80a00c09052d3fe60e3fc4368178fb6ea6123b6`, keeping their `wake_answer_owner` name and delivery keys so a deck that detects the function skips its own steer; their card retirement and parent-key transition changes are not ported.
- Seam: `wake_answer_owner`, `wake_reconcile_owner`, `wake_owner`, `answer_wake_text`, their calls, the replay digest carry in `command_answers`, and the session-lock source line in `bin/fm-captain-hold.sh`; `fm_parent_channel_lane` and its header paragraph in `bin/fm-parent-channel-lib.sh`; `feed_announced` and its `FM_CAPTAIN_ANSWER_ANNOUNCED` uses in `bin/fm-procevent.sh`; the wake paragraphs in `docs/captain-hold-lifecycle.md`, `docs/secondmate-parent-channel.md`, and `docs/configuration.md` (shared).
- Guard: `tests/fm-captain-hold-lifecycle.test.sh` owner-wake cases for main, local secondmate, and remote secondmate homes, the announced, owning-session, and reconcile-request cases, and the one-notification assertion in `test_board_answer_reaches_the_keyed_answer_intake`.
- Upstream: an answer closes or releases the call and publishes a secondmate's parent line, but wakes no owning session; drop once upstream wakes the owner on answer.

### teardown-archive-prune-bound

- Intent: status-archive retention stays an in-process walk with batched age scans, so a home with hundreds of task directories cannot leave teardown spinning with its locks held, and a failed scan warns once.
- Class: carried.
- Seam: `teardown_collect_status_archives`, `teardown_prune_status_archives`, their call in `teardown_retire_status`, and the scan-failure sentence of the status-archive header in `bin/fm-teardown.sh`, plus the find-case assertion of `test_status_archive_pruning_failure_warns_and_completes` in `tests/fm-teardown.test.sh` (shared).
- Guard: `tests/fm-teardown.test.sh` `test_status_archive_pruning_bounded_across_many_tasks`.
- Upstream: streams one `find` per task directory through a process substitution, which macOS Bash 3.2 keeps open until teardown's top-level command returns and whose 256th descriptor corrupts the shell's heap, and warns per directory; drop once upstream bounds the walk without a per-directory process substitution.

### host-lease-release-skip

- Intent: the supervision host skips its branch-lease release when no lease names the branch actor, so a slow main mutation holding the lease-command lock cannot delay a watcher cycle.
- Class: carried.
- Seam: `fm_lease_actor_holds_any` in `bin/fm-lease-lib.sh`, and its call in `release_branch_leases` plus the matching OWNERSHIP note in `bin/fm-supervision-host.sh` (shared).
- Guard: `tests/fm-supervision-host-fork.test.sh` `test_activation_skips_the_lease_lock_when_no_branch_lease_is_held`.
- Upstream: always runs `fm-lease.sh release-actor`, which waits for the lease-command lock that a guarded main mutation such as a teardown holds for its whole run; drop once upstream's release no longer waits for that lock when there is nothing to release.

### captain-alerts

- Intent: optional one-way away-outcome notifications; `docs/configuration.md` "Captain alerts to Discord".
- Class: carried.
- Seam: fork-only `bin/fm-captain-alert.sh` and `tests/fm-captain-alert.test.sh`, its away reach, arm, and return-health calls in `bin/fm-afk-contract.sh`, `bin/fm-afk-launch.sh`, and `bin/fm-afk-return.sh`, and the corresponding afk skill, architecture, configuration, scripts, and wedge-alarm prose (shared).
- Guard: `tests/fm-captain-alert.test.sh`.
- Upstream: has no equivalent one-way outcome notifier; drop once the same opt-in delivery, secrecy, failure reporting, and bounded queue behavior is available.

### captain-answer-task-link

- Intent: a ship or scout dispatched to answer part of a captain-held call records that link (`bin/fm-spawn.sh --answers`), and teardown names the still-open call when the answering task lands.
- Class: carried.
- Seam: the `--answers` flag, its preflight validation, `answers=` metadata, relaunch inheritance, and the commit-time `blocked-by` edge in `bin/fm-spawn.sh`; `fm_backlog_block` in `bin/fm-backlog-transition-lib.sh`; `TEARDOWN_ANSWERS` and `captain_answer_reminder` plus their header paragraph in `bin/fm-teardown.sh`; the matching lines in the captain-hold-lifecycle skill, `docs/captain-hold-lifecycle.md`, and `docs/configuration.md` (shared).
- Guard: `tests/fm-answers-link.test.sh`.
- Upstream: no equivalent link between a dispatched task and the call it answers; drop once upstream ships the same flag, edge, and close-time reminder.

## Incidental

- `ssh-remote-spelling`: equivalent shell quoting of the SSH remote prefix in `bin/fm-pr-health.sh`; realign when the same literal-scanning compatibility is available.
- `muse-fixture-symlink`: a fork fixture change that upstream PR #3539 duplicates.
- `pi-package-discovery`: fork-only `tests/pi-package.sh` and its callers in `tests/fm-calm-pi-extension.test.sh`, `tests/fm-pi-branch-extension.test.sh` and `tests/fm-pi-branch-live-e2e.test.sh` let SDK suites find a Homebrew Pi install; offer the discovery helper upstream and realign when taken.
- `hold-doc-layout`: `docs/captain-hold-lifecycle.md` keeps the fork's condensed layout around the hunks its entries own; realign the layout when convenient.
- `codex-verification`: the Codex busy-negotiation sentence in `bin/fm-busy-lib.sh` keeps the fork's verification wording; realign when convenient.
- `pi-custom-run-cases`: the custom-triggered run cases in `tests/fm-pi-branch-extension.test.sh` and `tests/fm-pi-watch-extension.test.sh` pin upstream's own handling with no divergent behavior of their own; realign when convenient.
- `pi-compatibility-notes`: Pi 1.0.3 provider, thinking, TUI and trust-dialog observations in the Pi harness reference, `bin/fm-busy-lib.sh` and `docs/verification/runtime-backends.md`, plus the regular-TUI fixture in `tests/fm-calm-pi-extension.test.sh`; consolidate into the upstream reference when it covers those versions.
- `pi-offline-tui-fixtures`: `tests/fm-pi-branch-responsiveness-live-e2e.test.sh`, `tests/fm-pr-follow-live-e2e.test.sh` and `tests/fm-calm-pi-queue-retention-live-e2e.test.sh` start past the first-run Radius splash using disposable Pi settings, keeping the live proofs offline and independent of operator configuration; realign when upstream fixtures do the same.
- `upstream-suite-splits`: upstream supervision-host and watch-triage split suites retain shared fixtures and fork-only cases in `tests/fm-supervision-host-fork.test.sh` and `tests/fm-watch-triage-fork.test.sh`; helper functions stay shared so bounds and fixture behavior remain consistent.
- `test-fixture-portability`: host-independent PATH and process-holder fixtures in `tests/fm-on.test.sh`, `tests/fm-remote-doctor.test.sh` and `tests/fm-remote-herdr-guard.test.sh`, Git-version-neutral hook refusal checks in `tests/fm-git-strip-ai-trailers.test.sh`, the open but unwritable stdout fixture in `tests/fm-public-followup.test.sh`, and condition-based waits in `tests/fm-watch-arm.test.sh`, `tests/fm-remote-job.test.sh`, `tests/fm-captain-hold-lifecycle.test.sh` and `tests/fm-herdr-groups.test.sh`, including the latter's physical temporary-socket path; realign when upstream fixtures preserve the same assertions on supported hosts.
- `fixture-diagnostics`: failure-only output improvements in `tests/fm-gotmp.test.sh`, `tests/fm-remote-secondmate-lifecycle-e2e.test.sh`, `tests/fm-spawn-pool-base-freshen.test.sh`, `tests/fm-remote-job-launchagent.test.sh` and `tests/fm-calm-pi-extension.test.sh`, plus whitespace-only layout in `tests/fm-remote-doctor.test.sh`; offer the fixes upstream and realign when taken.
- `fixture-assertions`: the Gemini no-key routing baseline in `tests/fm-bootstrap.test.sh` and the bounded-lint environment assertion in `tests/fm-ci-workflow.test.sh`; realign these equivalent test descriptions when convenient.
- Test adaptations in upstream-owned suites are not entries of their own; they ride under the entry whose behavior they pin, and the classification step flags any that pin nothing.
