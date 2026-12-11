# Away-mode injection wedge alarm

The away-mode sub-supervisor (`bin/fm-supervise-daemon.sh`) buffers escalations and injects them into Firstmate's own supervisor endpoint.
When injection cannot confirm a submit past `FM_MAX_DEFER_SECS`, `inject_wedge_alarm` raises a rate-limited alarm so the stall never stays invisible.
The active alert is pane-independent because a tmux status-line flash has no cross-backend equivalent and cannot reach an unattended captain reliably.
The durable marker and tmux flash remain as additional signals.

## Channels

`config/wedge-alarm` is local and gitignored.
It lists channel directives, one per non-empty, non-comment line, and every listed non-`off` channel fires best-effort.
`FM_WEDGE_ALARM_CHANNEL` overrides the file with one directive for focused testing.

- `off` disables every active alert while retaining the durable marker and tmux flash.
- `auto` or `default` resolves to `osascript` on macOS.
  Other platforms have no built-in OS channel, so configure `command:` when a durable marker alone is insufficient.
- `osascript` posts a macOS Notification Center banner outside the terminal pane.
- `sound:off` silences the built-in macOS banner, including `auto`; without it the banner keeps `Basso`, the unchanged default.
  A `config/wedge-alarm` or `FM_WEDGE_ALARM_CHANNEL` holding only `sound:off` retains `auto`; `sound:off` does not affect custom commands or other channels.
- `herdr` calls `herdr notification show` outside the supervised pane.
- `rex` writes a blocked `id=fm-wedge` program-status record plus a desktop notification on Firstmate's own Rex pane, and removes the record after the next delivered digest; it needs a Rex supervisor pane, and `auto` never selects it.
- `command:<cmd>` runs `<cmd>` through `sh -c` with the alarm summary as `$1` and on stdin, allowing delivery to a phone or pager service.
  `command:/path/to/xo/bin/fm-captain-alert.sh post "$1"` sends the alarm to the Discord captain alerts webhook ([configuration.md](configuration.md#captain-alerts-to-discord-env)).

An absent `config/wedge-alarm` behaves as `auto`, which is default-on on macOS.
This is deliberate because the alarm fires only after a genuine max-defer wedge and is rate-limited to at most once per max-defer window.

Append the preference without opening an editor with `printf '\nsound:off\n' >> "${FM_CONFIG_OVERRIDE:-${FM_HOME:-.}/config}/wedge-alarm"`; delete that line to restore sound.

Each channel is best-effort.
A missing binary or non-zero exit logs a warning and continues to the next channel without crashing the daemon loop.
A failed `command:` channel logs its exit status and its last stderr line, with URL query strings cut and the configured command still redacted, so a misconfigured channel says why it failed.
Every failed channel is also named on the first line of `state/.subsuper-inject-wedged`, which the return brief shows.
When every configured channel fails and the platform's OS channel was not among them, the alarm falls back to that OS channel, so a broken command channel alone never leaves it silent.
Every invocation is process-group bounded by `FM_WEDGE_ALARM_TIMEOUT_SECS`, which defaults to 10 seconds, including `command:`, `osascript`, `herdr`, and the test seam.
On timeout or daemon shutdown, the notifier process group is terminated and the next configured channel may run.
AppleScript receives the summary as an argv item rather than interpolated source, so summary text cannot alter the script.
See [`examples/wedge-alarm`](examples/wedge-alarm) for a copyable config.

## Away watchdog trigger

The fork-only away watchdog (`bin/fm-afk-sentinel.sh`) fires the same channels.
It runs detached, outside tmux and the harness, from `/afk` entry until the return, so it survives a lost fleet tmux server that takes the daemon down with it.
It alarms when the fleet's tmux server process or the watcher's liveness beacon stops, at most once per hour, and the return brief reports each finding as a gap.
Its script header owns the checks, thresholds, and files.

## Test safety

Every notifier routes through `FM_WEDGE_ALARM_EXEC` in `wedge_alarm_emit`.
When the daemon is sourced as a library, that seam defaults to `discard`, so a test cannot accidentally post a real notification.
`tests/wake-helpers.sh` replaces it with a recorder when a suite needs to assert channel selection and summary propagation.
Production leaves the seam unset and uses the configured real channels.
The away watchdog sources the daemon for its channels and then restores the seam to exactly what its own environment set, because it is an executed production program, so its tests set the recorder explicitly.

`tests/fm-daemon.test.sh` covers directive parsing, rate limiting, timeout and process-group cleanup, argv-safe dispatch, channel fallback, and safe `command:` summary delivery.
[`verification/supervision.md`](verification/supervision.md#wedge-alarm-channels) records the bounded manual macOS and Herdr channel proof.
