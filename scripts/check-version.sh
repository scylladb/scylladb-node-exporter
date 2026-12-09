#!/bin/bash
# Shared by ci.yaml and release.yaml so PR CI accepts exactly what the release accepts.
# Usage: check-version.sh [release-tag]
# With a release tag, also require it to be v<VERSION>: the packages take their
# version from VERSION, not from the tag, so a tag pushed before the VERSION bump
# would publish the new build under the previous release's file names.
v=$(cat "$(dirname "$0")/../VERSION")
# Release must be all digits (check-upstream bumps it); Docker tags allow 128 chars.
if ! [[ $v =~ ^[0-9]+(\.[0-9]+)*-[0-9]+$ && ${#v} -le 128 ]]; then
  echo "VERSION '$v' must look like <upstream>-<release>, e.g. 1.12.1-3, at most 128 chars" >&2
  exit 1
fi
if [[ $# -gt 0 && $1 != "v$v" ]]; then
  echo "release tag '$1' does not match VERSION '$v': expected 'v$v'. Bump VERSION before tagging, or tag the commit that has it." >&2
  exit 1
fi
