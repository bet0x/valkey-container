#!/usr/bin/env bash
set -Eeuo pipefail

alpine="$(
	bashbrew cat --format '{{ .TagEntry.Tags | join "\n" }}' https://github.com/docker-library/official-images/raw/HEAD/library/alpine:latest \
		| grep -E '^[0-9]+[.][0-9]+$'
)"
[ "$(wc -l <<<"$alpine")" = 1 ]
export alpine

debian="$(
	bashbrew cat --format '{{ .TagEntry.Tags | join "\n" }}' https://github.com/docker-library/official-images/raw/HEAD/library/debian:latest \
		| grep -vE '^latest$|[0-9.-]' \
		| head -1
)"
[ "$(wc -l <<<"$debian")" = 1 ]
export debian

cd "$(dirname "$(readlink -f "$BASH_SOURCE")")"

# an entry with "commit" is a build of a fork at a pinned commit (for example "mm"): it is not in the
# Valkey hashes file, so this script keeps its source, commit, url and sha256 and only updates the base images
pinned="$(jq -c 'with_entries(select(.value.commit))' versions.json)"

versions=( "$@" )
if [ ${#versions[@]} -eq 0 ]; then
	versions=()
	for dir in */; do
		dir="${dir%/}"
		# only the version directories ("X.Y", "X.Y-rc", "unstable") and the pinned entries, not other directories such as "examples"
		if [[ "$dir" =~ ^([0-9]+[.][0-9]+(-rc)?|unstable)$ ]] || jq -e --arg v "$dir" 'has($v)' <<<"$pinned" > /dev/null; then
			versions+=( "$dir" )
		fi
	done
	# a pinned entry whose directory does not exist yet ("apply-templates.sh" makes it)
	for pin in $(jq -r 'keys[]' <<<"$pinned"); do
		[ -d "$pin" ] || versions+=( "$pin" )
	done
	json='{}'
else
	json="$(< versions.json)"
fi
versions=( "${versions[@]%/}" )

packages="$(
	{ if [ -n "${VALKEY_HASHES_README:-}" ]; then cat -- "$VALKEY_HASHES_README"; else wget -qO- 'https://github.com/valkey-io/valkey-hashes/raw/main/README'; fi; } \
	| jq -csR '
		rtrimstr("\n")
		| split("\n")
		| map(
			# this capture will naturally ignore comments and blank lines
			capture(
				[
					"^hash[[:space:]]+",
					"(?<file>valkey-",
						"(?<version>([0-9.]+)(-rc[0-9]+)?|unstable)",
					"[.][^[:space:]]+)[[:space:]]+",
					"(?<type>sha256|sha1)[[:space:]]+", # this filters us down to just the checksum types we are prepared to handle right now
					"(?<sum>[0-9a-f]{64}|[0-9a-f]{40})[[:space:]]+",
					"(?<url>[^[:space:]]+)",
					"$"
				] | join("")
			)
			| {
				version: .version,
				url: .url,
				(.type): .sum,
			}
		)
	'
)"

for version in "${versions[@]}"; do
	export version rcVersion="${version%-rc}"
	if jq -e 'has(env.version)' <<<"$pinned" > /dev/null; then
		echo "$version: $(jq <<<"$pinned" -r '.[env.version].version') (pinned)"
		json="$(jq <<<"$json" -c --argjson pinned "$pinned" '
			.[env.version] = ($pinned[env.version] + {
				debian: { version: env.debian },
				alpine: { version: env.alpine },
			})
		')"
		continue
	fi
	if [ "$version" = "unstable" ]; then
		doc="$(
			jq <<<"$packages" -c '
				map(select(.version == "unstable"))[-1]
			'
		)"
	else
		doc="$(
			jq <<<"$packages" -c '
				map(
					select(
						.version
						| (
							startswith(env.rcVersion + ".")
							or startswith(env.rcVersion + "-")
						)
					)
				)[-1]
			'
		)"
	fi

	fullVersion="$(jq <<<"$doc" -r '.version')"
	echo "$version: $fullVersion"

	json="$(jq <<<"$json" -c --argjson doc "$doc" '
		.[env.version] = ($doc + {
			debian: { version: env.debian },
			alpine: { version: env.alpine },
		})
	')"
done

jq <<<"$json" . > versions.json
