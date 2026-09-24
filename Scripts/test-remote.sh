#!/bin/bash
#
# test-remote.sh - Run the test suite including the remote (ssh + rsync) tests.
#
# Starts a throwaway sshd on 127.0.0.1 that runs as you, with its own keys, so no
# real server and no ~/.ssh file is touched. Remote Login does not need to be on.
#
# Usage:
#   ./Scripts/test-remote.sh                      # all tests
#   ./Scripts/test-remote.sh --filter RemoteTests  # extra args go to `swift test`
#
set -euo pipefail

dir=$(mktemp -d /tmp/pairsync-sshd.XXXXXX)
trap 'kill "$(cat "$dir/sshd.pid" 2>/dev/null)" 2>/dev/null; rm -rf "$dir"' EXIT

ssh-keygen -q -t ed25519 -N '' -f "$dir/host_key"
ssh-keygen -q -t ed25519 -N '' -f "$dir/client_key"
cp "$dir/client_key.pub" "$dir/authorized_keys"
port=$((20000 + RANDOM % 10000))

cat > "$dir/sshd_config" <<EOF
ListenAddress 127.0.0.1
Port $port
HostKey $dir/host_key
AuthorizedKeysFile $dir/authorized_keys
PasswordAuthentication no
KbdInteractiveAuthentication no
StrictModes no
PidFile $dir/sshd.pid
Subsystem sftp /usr/libexec/sftp-server
EOF
/usr/sbin/sshd -f "$dir/sshd_config" -E "$dir/sshd.log"

cat > "$dir/ssh_config" <<EOF
Host pairsync-test
  HostName 127.0.0.1
  Port $port
  User $(id -un)
  IdentityFile $dir/client_key
  IdentitiesOnly yes
  StrictHostKeyChecking no
  UserKnownHostsFile /dev/null
  LogLevel ERROR
EOF

cd "$(dirname "$0")/.."
PAIRSYNC_TEST_HOST=pairsync-test PAIRSYNC_TEST_SSH_CONFIG="$dir/ssh_config" swift test "$@"
