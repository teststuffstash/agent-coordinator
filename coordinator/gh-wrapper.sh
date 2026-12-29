#!/bin/sh
# `gh`, with a live token per call. A GitHub App token lives about an hour; a session can outlive it.
#   1. $GH_TOKEN_FILE has a token (a mounted Secret the kubelet keeps current): use it. The file always
#      wins, also over a GH_TOKEN the caller set for this one command.
#   2. No file, or an empty one, and the launcher named this session's git-broker role: ask the broker for a new token.
#      Only the session's OWN start token is replaced: a caller that sets another GH_TOKEN for one
#      command (the intake token, a token it fetched itself) keeps the one it chose.
#   3. Otherwise, or when the broker does not answer: the inherited GH_TOKEN.
# The launcher (homelab agents/*-session.sh) sets LOOP_GIT_ROLE (coordinator | reviewer) and
# LOOP_GIT_START_TOKEN (the GH_TOKEN it fetched at start). Without both, step 2 is off.
: "${GH_TOKEN_FILE:=/var/run/coordinator-git/GH_TOKEN}"
sa=/var/run/secrets/kubernetes.io/serviceaccount
if [ -r "$GH_TOKEN_FILE" ] && [ -s "$GH_TOKEN_FILE" ]; then
  GH_TOKEN="$(cat "$GH_TOKEN_FILE")"; export GH_TOKEN
elif [ -n "${LOOP_GIT_ROLE:-}" ] && [ -n "${LOOP_GIT_START_TOKEN:-}" ] \
  && [ "${GH_TOKEN:-}" = "$LOOP_GIT_START_TOKEN" ] && [ -r "$sa/token" ] && [ -r "$sa/namespace" ]; then
  # The bearer goes in on stdin, so it is not in the process list.
  new="$(printf 'Authorization: Bearer %s\n' "$(cat "$sa/token")" \
    | curl -fsS --connect-timeout 2 --max-time 5 --retry 1 --retry-delay 1 --retry-connrefused -H @- \
      "http://git-broker.agent-egress.svc.cluster.local:8080/loop-git-token?ns=$(cat "$sa/namespace")&role=$LOOP_GIT_ROLE")" || new=""
  if [ -n "$new" ]; then
    # The start token moves with it, so a `gh` that this one starts (an alias, an extension) renews too.
    GH_TOKEN="$new"; LOOP_GIT_START_TOKEN="$new"; export GH_TOKEN LOOP_GIT_START_TOKEN
  else
    echo "gh-wrapper: the git broker gave no token; using the session's start token" >&2
  fi
fi
exec /usr/bin/gh "$@"
