#!/usr/bin/env bash
# Unit-test python_meets_minimum from install.sh. Does not install anything.
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
fn=$(awk '
    $0 ~ /^python_meets_minimum\(\)/ { capture = 1 }
    capture { print }
    capture && $0 ~ /^}$/ { exit }
' "$ROOT/install.sh")
if [ -z "$fn" ]; then
    echo "python_meets_minimum not found in install.sh" >&2
    exit 1
fi
# shellcheck disable=SC1090
eval "$fn"

assert_ok() {
    if ! python_meets_minimum "$1"; then
        echo "expected $1 to satisfy >= 3.10" >&2
        exit 1
    fi
}
assert_no() {
    if python_meets_minimum "$1"; then
        echo "expected $1 to be rejected (< 3.10 or not a version)" >&2
        exit 1
    fi
}

# These pass a lexicographic [[ < "3.10" ]] check and must not.
for ver in 3.2 3.7 3.8 3.9; do
    assert_no "$ver"
done
# These fail that string check (or are below 3.10 for real) and stay rejected.
for ver in 2.7 3.0 3.1 3 3. 10. 1.12; do
    assert_no "$ver"
done
# 10.0 is less than "3.10" as text, and must be accepted.
for ver in 3.10 3.11 3.12 3.13 4.0 10.0 3.10.1; do
    assert_ok "$ver"
done
assert_no "3.8.20"
assert_no "3.9.0"
assert_no ""
assert_no "3.10-dev"
assert_no abc

echo "python_meets_minimum ok"
