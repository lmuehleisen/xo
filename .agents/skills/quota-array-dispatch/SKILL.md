---
name: quota-array-dispatch
description: >-
  Load when a crew-dispatch rule or default resolves to more than one profile candidate, the dispatch configuration declares lanes of model classes, or a Claude or Codex ship or scout is dispatched from a home that declares the corresponding account list.
user-invocable: false
metadata:
  internal: true
---

# quota-array-dispatch

This skill is the single owner of the completion-aware profile-array selection procedure.
`AGENTS.md` section 4 owns the always-loaded intake boundary, load trigger, malformed-config refusal, every-candidate accounting, and strongest-reasoning/tie safety rules.
`harness-adapters` owns harness verification, model/provider discovery, and effort fallback.
`quota-axi` remains data-only: it publishes comparable selection scalars and never recommends, selects, ranks, or infers a route.
Do not add a daemon, opaque composite score, routing wrapper, hard-coded model-specific policy, or producer-side route recommendation.
The [worker helper](../../../bin/fm-quota-choose.sh) and [typed resolver](../../../docs/configuration.md#typed-dispatch-resolution-env-fm_dispatch_provider-fm_dispatch_model) own their deterministic mapping boundaries.

## Shared-quota opt-out

When the home's `config/crew-dispatch.json` declares a top-level `"shared_quota": true`, this home draws every provider's usage from one single shared budget, so per-provider quota rows do not describe what is left, and this skill's quota snapshot, the quota parts of the eligibility and runway gates, and spend-metric ranking are off by home declaration.
Make no `quota-axi` call, apply no quota row, quota floor, runway gate, or spend-metric rank, and choose the matched rule's first declared profile that its authoritative catalog supports and that meets the required reasoning class; catalog eligibility and reasoning-class fit still apply.
`preferred_provider` is not a quota signal, so it still applies: `preferred_provider` still narrows the pool; declared order then picks within it.
Account for every candidate as always, stating in place of quota evidence that quota ranking is off by home declaration.
The declared value must be a boolean; anything else is an actionable configuration error.

## Worker-side quota helper

The canonical shell helper for a worker that has already performed its model-selection reasoning and now needs to pick the first viable candidate is `bin/fm-quota-choose.sh`.
Pass it the intake's already-captured default TOON or permitted JSON fallback through stdin or `--snapshot`; it never takes another quota snapshot, so it selects from the same quota state as the intake.
Pass each candidate as `harness:model`, with earlier candidates preferred.
The helper's header owns its provider mapping and quota selection mechanics.
An `exhausted_now` runway vetoes the candidate.
The helper selects a candidate only when its applicable quota has a known `effectivePercentRemaining` greater than zero.
This is an optional narrow helper with a known limitation: it maps each harness to one primary provider family only, so a candidate whose established provider differs from that primary family is checked against the wrong quota row.
omp has no primary family, so the helper keys an `omp:` candidate on its model prefix, mapping only `openai-codex/` and `claude-bridge/` and refusing every other prefix; the helper's header owns that mapping.
Authoritative multi-provider routing - including provider discovery from the harness catalog and quota matching by that explicit provider - stays owned by this skill's intake procedure above and AGENTS.md section 4, not by the helper.
Use it only when the brief already fixed the candidate order and every candidate's provider is the harness's primary family.
It does not replace the reasoning-class, runway-feasibility, or authentication gates above.
Firstmate can optionally arm `bin/fm-procevent-quota.sh` for a recurring mid-task check that wakes when the tracked provider drops below its configured threshold or its runway becomes `exhausted_now`.
The opt-in [typed resolver](../../../docs/configuration.md#typed-dispatch-resolution-env-fm_dispatch_provider-fm_dispatch_model) has its own documented gates.
It never removes this skill's authority, and its `ambiguous`, `escalate`, and `error` outcomes return here.

## Declared account lists

When the home declares `config/claude-accounts` or `config/codex-accounts`, each candidate on that runner is one candidate per declared account, and the spawn needs the chosen account as `--account <entry>`.
Measure them with `bin/fm-claude-account-quota.sh [--model <model>]` or `bin/fm-codex-account-quota.sh [--model <model>]` instead of the default TOON's single `claude` or `codex` row, which reads only the ambient account; `bin/fm-account-quota-lib.sh` owns the per-account read and output.
It prints data only, never a choice: each account's applicable scopes and any uncertainty it could not measure.
Apply the three gates below to each account's rows, taking a projected runway's time from the row's own `usableRunwaySeconds`.
Use one metric for the whole intake: if any report or snapshot selects `spendPressure`, rank solely by that metric and leave candidates without it unranked.
Otherwise use legacy `spendPriority` throughout. Rank eligible accounts by their limiting scope and pass the chosen entry as `--account <entry>`.
A genuine tie or no rankable account is the same terminal case as below: decide in the open from the rows or ask the captain, never by file order.
Account for every declared account in the rationale, including unmeasured ones.
A typed-resolver `clear` profile for a runner with a declared list still needs this step's `--account`.
The account is chosen once, at intake: a relaunch keeps the recorded one, and only an explicit `--account` relaunch moves a task ([`docs/configuration.md`](../../../docs/configuration.md#several-claude-accounts-configclaude-accounts) owns the contract and its [Codex specifics](../../../docs/configuration.md#several-codex-accounts-configcodex-accounts)).

## Read the default TOON

When the home declares the [shared-quota opt-out](#shared-quota-opt-out), skip this section's quota reading and every quota-derived check built on it (quota rows, floors, runway, and spend-metric ranking); catalog eligibility and reasoning-class fit still apply.
Use `bin/fm-quota-read.sh` for every quota or auth read; it applies the [home provider scope](../../../docs/configuration.md#quota-provider-scope-configquota-providers) and refuses malformed configuration.

Start each intake by running `bin/fm-quota-read.sh` once with no `--json`, and reuse that TOON for every candidate.
The default `quota[]` block carries `spendPriority` beside `effectivePercentRemaining`, `runway`, `confidence`, `limitedBy`, and `resetsAt`; newer builds append `spendPressure`.
Sparse `exhaustion[]` carries finite-runway seconds, and sparse `attention[]` names auth, stale, and unmeasurable facts.
Choose the spend metric once for the entire intake snapshot: when TOON has a `spendPressure` column, or any JSON scope's `selection` has that property, use `spendPressure` for every candidate and bound.
Only an older snapshot with no such column or property uses legacy `spendPriority` throughout.
A missing, unknown, or nonnumeric selected score stays unranked; never fall back to another formula for one provider or scope, and retain the selected metric if the permitted JSON fallback is needed.
The selected metric is the only quota-perspective ranker after the three gates below.
Do not reconstruct it from headroom, reserve, pace, or window lists.

After reading the TOON, fall back to one `bin/fm-quota-read.sh --json` call only when that TOON is genuinely ambiguous for the decision, or when the installed quota-axi is somehow below the floor so its TOON lacks `spendPriority`.
Ambiguous includes a schema 6 account lane whose membership cannot be proved from TOON, which omits `accountKeys`, even when a `default` row is present.
Match that lane with the permitted JSON fallback before using any default-account evidence.
Ambiguous also means a candidate's selected score is the literal `unknown` or unmeasurable, a real tie still needs extra evidence, or a candidate's eligibility is unclear from `quota[]` plus `attention[]`.
The fallback therefore has an explicit TOON-then-JSON call sequence; reuse its JSON result and do not take any further quota snapshots.
Below-floor is rare: bootstrap enforces `FM_QUOTA_AXI_MIN` and normally reports `OUTDATED` before dispatch; if an intake somehow reaches an older build whose TOON lacks `spendPriority`, use the defensive `--json` fallback rather than treating the missing scalar as healthy.
`--json` is a defensive belt, not a habit; never reach for it because it feels more complete.
Read `bin/fm-quota-read.sh auth --json` only when a candidate's credential surface is in question.

For each candidate, preserve explicit `harness`, `model`, and `provider`; `harness-adapters` owns identity, and model/provider never infer harness.

## Three gates, then provider preference and the selected score

Apply the three cheap orthogonal gates first.
The selected score ranks only among candidates that pass all three.
It cannot override a hard-gate failure, and it is never hidden inside a new composite score.

### 1. Eligibility

Outside those documented mappings, deterministic shell must not infer a provider family or credential store from a harness, model, or source name.
You establish the remaining relations yourself, in the open, from the candidate's own authoritative catalog (`harness-adapters` owns the per-harness discovery surface) plus the one intake snapshot.

Confirm the catalog lists the candidate's model and record the provider family it reports.
A model the catalog does not list is concrete contradictory evidence: block that candidate and quote the catalog result.
Apply quota at the granularity the vendor actually supplies.
A provider-level or `all_models`/`all_products` scope bounds every model you established in that family within the candidate's matched account, including one with no window of its own.
A named-model or named-product scope is an additional bound for that model alone.
A scope the vendor reports outside those names, such as an Antigravity tier, bounds a candidate only when its profile declares that exact scope as `quota_scope` or a verified route rule below maps it; never infer the tier from the model name.
Match the candidate to its `quota[]` row by that established provider, account membership, and scope.
For schema 6, bind the candidate lane by membership in published `accountKeys`, or exact `accountKey` on older single-key rows: a Pi lane uses its auth provider id such as `openai-codex-work`, native Codex and Pi `codex-native/` use `codex-home`.
Only when no row contains the lane may the unique `default` membership row be used; overlapping membership is malformed evidence, never a default fallback.
Schema 5 continues to bind by provider alone.
Never pick a row by position or sum rows across accounts; no matched row is unmeasured.
A stale, auth-required, or unmeasurable scope is named in `attention[]` instead of a fabricated number.

A candidate authenticates through its own tuple's surface; another harness's CLI can never gate it, and `harness=pi` with `model=xai/grok-*` is Pi using xAI rather than the standalone Grok CLI.
`bin/fm-quota-read.sh auth --json` lists each provider's credential sources independently, so read the one source the candidate actually uses rather than collapsing a provider to a single status.
A provider can carry a healthy source beside a missing or expired one; the unused source's state is not the candidate's state.
A Pi-hosted family may authenticate through the vendor's own store with no `pi:`-prefixed source at all, which is normal and never evidence against the candidate.

Uncertainty and ineligibility are different findings:

- No model-level window, no matching auth source, an unmeasurable or `unknown` scope, or a surface quota-axi does not model at all is disclosed uncertainty.
  Keep the candidate eligible, state the unknown, and prefer known viable evidence when otherwise comparable.
- An expired credential is a short-lived session token the owning vendor renews on next use, not a sign-out.
- Only concrete contradictory evidence blocks: an authoritative catalog proving the model unsupported, or proof that the credential the candidate actually selects is unusable.
- Reserve login wording for that proven-unusable case, and name the harness, model, surface, and evidence.

When a credential's local classification is the only thing standing between a candidate and a block, get ground truth before blocking.
`bin/fm-vendor-auth-probe.sh` is the only approved vendor-credential probe; its `--help` owns the registered probes and mechanics.
It takes no harness, model, or provider and returns a fact, not a route: only `authenticated` and `unauthenticated` are ground truth, while `indeterminate`, `timeout`, and `unavailable` establish nothing and must never be read as either outcome.
Never launch a vendor CLI yourself, and never probe a credential store the candidate does not use.
Grok prepaid `credits` are unrelated to paid-window headroom; never read them as exhaustion.

Malformed configuration is an actionable error, not a candidate to rank around.

### 2. Reasoning-class fit

Keep only candidates that meet the required reasoning class for this task (a simple bug fix versus very-difficult design).
Never use the selected score or remaining quota to silently replace that class.
When every remaining candidate is tight, dispatch inside the strongest-reasoning class if one of those candidates can proceed, or stop and report that the strongest-class choice cannot proceed rather than downgrading it to spend or conserve quota.

### 3. Runway feasibility floor

Known runway that will not last until the inspectable likely-completion horizon fails this gate, even when that candidate has the highest selected score.
Read `runway` from the `quota[]` row: `through_reset` passes this generic feasibility floor because the window reaches its refill without exhausting; never compare its `resetsAt` with the completion horizon as though reset were an exhaustion deadline.
`exhausted_now` is zero, and `projected_exhaustion` uses the matching `exhaustion[]` row's `usableRunwaySeconds`.
A high selected score on a nearly empty window that will exhaust soon must not route into a mid-task stall.
Unknown or unmeasurable runway stays eligible with disclosed uncertainty and is never assumed to pass.
Do not invent a generic percentage floor, and honor an explicit captain floor for a candidate when one exists.

## Rank by the selected score

Among candidates that pass all three gates, first apply the optional top-level `preferred_provider` from `config/crew-dispatch.json`.
Its schema is owned by [Crew dispatch profiles](../../../docs/configuration.md#crew-dispatch-profiles-configcrew-dispatchjson).
Within the already matched rule or default, restrict ranking to eligible candidates of that family when any remain.
Do not introduce other profiles, change a Claude-only rule, or override an explicit captain choice or approval requirement.
Only concrete evidence that every matched preferred candidate is ineligible authorizes fallback to other families.
Unknown quota, missing account evidence, and unrankable scalars do not establish ineligibility.
If preferred candidates remain eligible but none can be ranked, escalate with that uncertainty instead of switching families.
When no matched profile belongs to the preferred family, preserve the rule's candidate set.
With the field absent, keep the existing candidate set unchanged.
Print the preferred-family decision, including the reason for any fallback.

Within the resulting candidate set, pick the highest known value of the snapshot's selected metric.
For `spendPressure`, positive means behind a steady spending schedule, zero means its limiting budget window is on schedule, and negative means ahead.
Legacy `spendPriority` retains its historical-burn meaning.
Rank only finite values in [-100,100] with `selection.status == known`.
Contradictory stale/auth-required state with claimed known headroom is invalid evidence.
Never treat absent, `unknown`, or invalid selected scores as zero or healthy.
Missing or unknown scores keep candidates eligible with disclosed uncertainty; prefer known viable evidence when otherwise comparable.
The [shared quota validator](../../../bin/fm-quota-axi-lib.sh) refuses malformed or contradictory snapshots, including out-of-range numeric scores.
After the permitted TOON-to-JSON fallback, escalate instead of routing if no candidate can be ranked or runway uncertainty prevents proving the feasibility floor for any candidate that could be selected.
Show the chosen metric name and score or literal `unknown` in the rationale.

When the local [quota planning overrides](../../../docs/configuration.md#quota-planning-overrides-configquota-planningjson) file is present, the typed resolver already applies any active override to the selected metric and prints the planning value under that metric's name beside its `native_` value, with a `planning: active` or `planning: inactive` line.
Rank by the resolver's printed value in that case and name the planning horizon and expiry in the rationale.
Never recompute a planning value by hand from window lists, and never apply one the resolver did not print.
An absent or inactive override means the native scalar above is the whole ranking evidence.

Do not compare headroom against runway by hand.
Do not use pace or signed reserve as a later tie-break layer.
Do not read `aheadWindowIds`, `behindWindowIds`, `onPaceWindowIds`, `limitingWindowIds`, or other window-id lists to reconstruct what the selected score already computed.

Genuine ties: stop and report every tied candidate for captain choice.
Do not select by array order, harness name, or another arbitrary identity ordering.
Report duplicate concrete profiles as a configuration error.

Account for every candidate visibly before selecting or escalating, naming its catalog evidence, provider relation, applicable quota and authentication facts, remaining uncertainty, fit and reasoning class, the selected metric and score, and runway-versus-horizon result.
A blocked credential report must name `harness`, `model`, authentication surface, and concrete failure evidence; never emit a bare `Grok unauthenticated` statement.
Never conclude with an unexplained "best quota" label.

## Lane configurations

When `config/crew-dispatch.json` declares lane rules, the configuration chooses the model class and code chooses the provider route; [Lanes and model classes](../../../docs/configuration.md#lanes-and-model-classes) owns the schema and semantics.

- Choose the lane from the resolver's Choice answer. When the router key is off or the lane is already clear, pick the lane by judgment and run `bin/fm-dispatch-resolve.sh <brief> --project <name> --lane <lane>`. Direct selection needs no router key. A configured checker can still receive the task text after the never-send scan permits it.
- Pass one `--data-tag` for each data tag the task carries, so a class's data policy admits or refuses it in code; when the task's data is unclear, pass no allow tag and let the policy refuse.
- An allow tag reserved for one-off exceptions is passed only on the captain's word for that task.
- A `clear` lane result has applied eligibility, floors, and runway to every route, but the reasoning-class gate above remains yours.
- When the rules declare a [top-lane check](../../../docs/configuration.md#top-lane-check-lane_check), read `lane:` for the selected lane and `lane_check:` for the checker's action.
  Route your own top-lane pick, such as one after an unsure result, through `--lane` so the check covers it, and keep a top lane against the check only with `--keep-lane <reason>` on the resolver, for example the captain's explicit lane or model choice for that task, never by a bare `--dispatch-override` at spawn.
- A lane gated by `approval` escalates with its candidates; launch it only on the captain's word for that task.
- For a second opinion, read `model_family=` from the originating task's `state/<id>.meta` and resolve the same lane with `--exclude-family <family>`; when the origin recorded no family, ask rather than guess one.
- A chosen class marked `experiment` is a trial route: note it in the backlog item, and flag the trial when relaying its result so the comparison stays visible.
- Experiments such as evaluation runs or calibration arms are exempt from lanes: launch each arm with its explicit `--harness`, `--model`, and `--effort` flags instead of resolving a lane.
