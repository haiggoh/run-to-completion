#!/usr/bin/env bash
# Test double for macOS `osascript`, installed into a temp PATH dir as `osascript`.
# Never drives Terminal.app. Behaviour is chosen by the script text passed with -e:
#   "do script"   -> append the script to $FAKE_OSA_LOG, print a window id (42)
#   "get busy"    -> print the first line of $FAKE_OSA_BUSY (consumed; default "true");
#                    on the first busy read, touch $FAKE_OSA_TOUCH when it is set
#   "get tty"     -> /dev/ttys0FAKE
#   "get history" -> cat $FAKE_OSA_HISTORY
#   FAKE_OSA_DENY=1  -> "do script" fails like a macOS Automation denial (-1743, stderr, exit 1)
#   FAKE_OSA_FAIL=1  -> "do script" fails with a generic AppleScript error (-600, stderr, exit 1)
# Env: FAKE_OSA_LOG, FAKE_OSA_BUSY, FAKE_OSA_TOUCH, FAKE_OSA_HISTORY, FAKE_OSA_ENV, FAKE_OSA_DENY,
#      FAKE_OSA_FAIL (all optional).
set -u
case "${1:-}" in -h|--help) echo "fake osascript for tests (see header)"; exit 0 ;; esac
script="${2:-}"
case "$script" in
	*"do script"*)
		if [ -n "${FAKE_OSA_DENY:-}" ]; then
			echo "0:12: execution error: Not authorized to send Apple events to Terminal. (-1743)" >&2; exit 1
		fi
		if [ -n "${FAKE_OSA_FAIL:-}" ]; then
			echo "0:12: execution error: Application isn't running. (-600)" >&2; exit 1
		fi
		[ -n "${FAKE_OSA_LOG:-}" ] && printf '%s\n----\n' "$script" >> "$FAKE_OSA_LOG"
		# the NAMES (never values) of the env osascript ran with — a Terminal.app this call
		# cold-starts would inherit it (1.7.11)
		[ -n "${FAKE_OSA_ENV:-}" ] && env | cut -d= -f1 | sort > "$FAKE_OSA_ENV"
		echo 42 ;;
	*"get busy"*)
		if [ -n "${FAKE_OSA_TOUCH:-}" ] && [ ! -e "$FAKE_OSA_TOUCH" ]; then : > "$FAKE_OSA_TOUCH"; fi
		if [ -n "${FAKE_OSA_BUSY:-}" ] && [ -s "$FAKE_OSA_BUSY" ]; then
			head -1 "$FAKE_OSA_BUSY"
			tail -n +2 "$FAKE_OSA_BUSY" > "$FAKE_OSA_BUSY.next"; mv "$FAKE_OSA_BUSY.next" "$FAKE_OSA_BUSY"
		else
			echo true
		fi ;;
	*"get tty"*)
		echo /dev/ttys0FAKE ;;
	*"get history"*)
		[ -n "${FAKE_OSA_HISTORY:-}" ] && cat "$FAKE_OSA_HISTORY" ;;
	*) echo "fake osascript: unhandled script" >&2; exit 1 ;;
esac
