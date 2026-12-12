#!/usr/bin/env bash
# Drift guard for the canonical M0 smoke list (Q-133, docs/94 §9).
#
# M0 smoke scripts carry a `# m0-smoke` header marker. This guard requires:
#   - every marked `scripts/smoke_*.sh` appears in scripts/m0_smoke_list.sh
#   - every listed entry exists, is tracked, is git mode 100755, and is marked
# It prints one summary line on stdout and exits non-zero on drift:
#
#   M0_LIST status=ok entries=16 missing=0 stale=0
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIST_SCRIPT="$ROOT/scripts/m0_smoke_list.sh"

if ! marker="$(bash "$LIST_SCRIPT" --marker)"; then
	echo "M0_LIST status=error entries=0 missing=0 stale=0" >&2
	exit 1
fi

# Enumerate without validation so a broken list entry is reported as stale
# rather than stopping at the list script's first failure.
if ! list_names="$(bash "$LIST_SCRIPT" --names --no-validate)"; then
	echo "M0_LIST status=error entries=0 missing=0 stale=0" >&2
	exit 1
fi
mapfile -t names <<<"$list_names"

declare -A listed=()
for name in "${names[@]}"; do
	listed["$name"]=1
done
entries="${#names[@]}"

missing=0
stale=0

# A marked smoke that is not in the list means the list is missing an entry.
while IFS= read -r script; do
	[[ -n "$script" ]] || continue
	if head -n 5 "$ROOT/$script" | grep -qxF "$marker"; then
		name="${script#scripts/smoke_}"
		name="${name%.sh}"
		if [[ -z "${listed[$name]:-}" ]]; then
			echo "M0_LIST error: $script has '$marker' but is missing from scripts/m0_smoke_list.sh" >&2
			missing=$((missing + 1))
		fi
	fi
done < <(find "$ROOT/scripts" -maxdepth 1 -type f -name 'smoke_*.sh' -printf '%P\n' | sed 's#^#scripts/#' | sort)

# A listed entry must still exist and keep the marker and git mode.
for name in "${names[@]}"; do
	script="scripts/smoke_$name.sh"
	if [[ ! -f "$ROOT/$script" ]]; then
		echo "M0_LIST error: listed entry $name -> $script is absent from the repo" >&2
		stale=$((stale + 1))
		continue
	fi

	mode_bits="$(git -C "$ROOT" ls-files -s -- "$script" | awk 'NR == 1 { print $1 }')"
	if [[ -z "$mode_bits" ]]; then
		echo "M0_LIST error: listed entry $script is not tracked by git" >&2
		stale=$((stale + 1))
	elif [[ "$mode_bits" != "100755" ]]; then
		echo "M0_LIST error: listed entry $script has git mode $mode_bits, expected 100755" >&2
		stale=$((stale + 1))
	fi

	if ! head -n 5 "$ROOT/$script" | grep -qxF "$marker"; then
		echo "M0_LIST error: listed entry $script does not carry '$marker'" >&2
		stale=$((stale + 1))
	fi
done

if (( missing > 0 || stale > 0 )); then
	echo "M0_LIST status=error entries=$entries missing=$missing stale=$stale"
	exit 1
fi

echo "M0_LIST status=ok entries=$entries missing=0 stale=0"
