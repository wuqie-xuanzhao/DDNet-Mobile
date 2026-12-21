#!/usr/bin/env bash
# Shared semantic version -> numeric build code helper for iOS builds.
# Keep in sync with scripts/mobile-version.ps1.

mobile_version_code() {
	local version="${1#[vV]}"
	local re='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*))?(-([0-9A-Za-z.-]+))?(\+[0-9A-Za-z.-]+)?$'
	[[ $version =~ $re ]] || {
		echo "Invalid version name '$1'. Expected semantic version such as 0.4.1 or 0.4.2-preview.1." >&2
		return 1
	}

	local major="${BASH_REMATCH[1]}"
	local minor="${BASH_REMATCH[2]}"
	local patch="${BASH_REMATCH[4]:-0}"
	local pre="${BASH_REMATCH[6]}"

	(( minor <= 99 && patch <= 99 )) || {
		echo "Unsupported version '$1': minor and patch must be 0..99." >&2
		return 1
	}

	local suffix=500
	if [[ -n "${pre}" ]]; then
		if [[ ${pre} =~ ([0-9]+)$ ]]; then
			suffix="${BASH_REMATCH[1]}"
		else
			suffix=1
		fi
		(( suffix >= 0 && suffix <= 499 )) || {
			echo "Unsupported prerelease '${pre}': trailing sequence must be 0..499." >&2
			return 1
		}
	fi

	# 1_000_000_000 is above historical date-based codes (e.g. 202612211),
	# preserving upgrade paths from v0.4.0/v0.4.1.
	local code=$((1000000000 + major * 10000000 + minor * 100000 + patch * 1000 + suffix))
	(( code <= 2100000000 )) || {
		echo "Version code ${code} for '$1' exceeds 2,100,000,000." >&2
		return 1
	}
	printf '%s' "${code}"
}

resolve_mobile_version_override() {
	if [[ -n "${DDNET_VERSION_CODE:-}" ]]; then
		[[ ${DDNET_VERSION_CODE} =~ ^[1-9][0-9]*$ ]] && (( DDNET_VERSION_CODE <= 2100000000 )) || {
			echo "DDNET_VERSION_CODE must be a positive integer <= 2100000000." >&2
			return 1
		}
		printf '%s' "${DDNET_VERSION_CODE}"
	else
		mobile_version_code "$1"
	fi
}
