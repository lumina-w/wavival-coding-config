#!/usr/bin/env bash
# Single source of truth for the commit subject format. Sourced by
# guard_commit_format.sh (Claude Code hook) and by the global git commit-msg
# hook, so both accept and reject exactly the same subjects. Change the rules
# here and nowhere else.
#
# Format: type(scope)!: description
#   - type and scope come from the closed lists below, scope is mandatory
#   - description starts lowercase and has no trailing period
#   - the whole subject is at most COMMIT_SUBJECT_MAX characters
#   - subjects git generates itself (`Merge `, `Revert "`) are never validated,
#     so an emergency revert is not blocked

COMMIT_TYPES='feat|fix|docs|style|refactor|perf|test|build|ci|chore|revert'
COMMIT_SCOPES='api|ui|db|auth|ci|deploy|docs|config|tests|security|deps|core|seo|a11y'
COMMIT_SUBJECT_MAX=72

# commit_subject_check SUBJECT
# Returns 0 when SUBJECT is acceptable. Otherwise returns 1 and sets
# COMMIT_SUBJECT_ERROR to a one-line reason.
commit_subject_check() {
  # C locale: length counts bytes and [A-Z] is ASCII only, whatever the caller's
  # locale, so both hooks give the same answer.
  local LC_ALL=C subject=$1
  COMMIT_SUBJECT_ERROR=""

  # git strips trailing whitespace from the message itself.
  subject=${subject%"${subject##*[![:space:]]}"}

  case $subject in
    'Merge '* | 'Revert "'*) return 0 ;;
  esac

  if [ -z "$subject" ]; then
    COMMIT_SUBJECT_ERROR="the subject line is empty"
    return 1
  fi

  if [ "${#subject}" -gt "$COMMIT_SUBJECT_MAX" ]; then
    COMMIT_SUBJECT_ERROR="the subject is ${#subject} characters, the limit is ${COMMIT_SUBJECT_MAX}"
    return 1
  fi

  local re='^('"$COMMIT_TYPES"')\(('"$COMMIT_SCOPES"')\)(!?): (.+)$'
  if [[ $subject =~ $re ]]; then
    local description=${BASH_REMATCH[4]}
    if [[ $description =~ ^[A-Z] ]]; then
      COMMIT_SUBJECT_ERROR="the description after the colon must start in lowercase"
      return 1
    fi
    if [[ $description == *. ]]; then
      COMMIT_SUBJECT_ERROR="the subject must not end with a period"
      return 1
    fi
    return 0
  fi

  # Not valid: say why, most specific reason first.
  local shape='^([A-Za-z]+)(\(([^)]*)\))?(!?): '
  if [[ $subject =~ $shape ]]; then
    local type=${BASH_REMATCH[1]} scope=${BASH_REMATCH[3]} has_scope=${BASH_REMATCH[2]}
    if ! [[ $type =~ ^($COMMIT_TYPES)$ ]]; then
      COMMIT_SUBJECT_ERROR="unknown type '${type}'"
    elif [ -z "$has_scope" ]; then
      COMMIT_SUBJECT_ERROR="the scope is mandatory: ${type}(scope): description"
    elif ! [[ $scope =~ ^($COMMIT_SCOPES)$ ]]; then
      COMMIT_SUBJECT_ERROR="unknown scope '${scope}'"
    else
      COMMIT_SUBJECT_ERROR="the description is empty"
    fi
  else
    COMMIT_SUBJECT_ERROR="it does not look like type(scope): description"
  fi
  return 1
}

# The valid types and scopes as comma-separated lists, for error messages.
commit_types_list() { printf '%s' "${COMMIT_TYPES//|/, }"; }
commit_scopes_list() { printf '%s' "${COMMIT_SCOPES//|/, }"; }
