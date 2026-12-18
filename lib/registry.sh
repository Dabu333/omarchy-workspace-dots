# shellcheck shell=bash disable=SC2034  # REG_* are read by the scripts that source this
# The reader of lib/agents/registry, the agents this plugin knows, with
# every column checked. Sourced by install.sh / uninstall.sh and the tests
# (the helper reads only names and process names, on every call, itself);
# the registry itself is read as text, never sourced, never evaluated. A row is eight
# columns separated by blanks, "#" starts a comment, "-" stands for none:
#   name shape detect comm home env file flags
# Each column must match its pattern (below; docs/design.md, "The
# registry"), else the row is ignored as a whole and its line number goes
# into REG_BAD; so is a row whose name, or one of whose process names, an
# earlier row holds. Character sets are ASCII ranges (bash 5's default
# globasciiranges), so a non-ASCII character never passes.
AGENTS=()
REG_BAD=()
declare -A REG_SHAPE=() REG_DETECT=() REG_COMM=() REG_HOME=() REG_ENV=() REG_FILE=() REG_FLAGS=()
# Which agent a process name belongs to (the helper's walk asks this).
declare -A COMM_OWNER=()

# registry_row <8 columns>: whether the row passes every pattern.
#   name    ^[a-z][a-z0-9]{0,15}$, no earlier row of that name
#   shape   events | events-inplace | key | yaml | file
#   detect  - or a comma list of program names, [A-Za-z0-9._-]{1,64}, none
#           starting with "-" (they reach command -v)
#   comm    - or a comma list of process names, [A-Za-z0-9._-]{1,15} (the
#           kernel's comm length), none held by an earlier row
#   home    ~/ and then [A-Za-z0-9._/-], no "..", no path segment that is
#           empty or "." (a//b, a/, ~/.)
#   env     - or ^[A-Z_][A-Z0-9_]*$
#   file    [A-Za-z0-9._/-], starting with [A-Za-z0-9._], no "..", no path
#           segment that is empty or "." (a//b, a/, ., ./a)
#   flags   - or rm-empty
# The character test on a whole list comes first, so its unquoted split
# meets no glob character.
registry_row() {
  local c IFS=,
  [[ $1 == [a-z]* && ${#1} -le 16 && $1 != *[!a-z0-9]* && -z ${REG_SHAPE[$1]+x} ]] || return 1
  case $2 in events | events-inplace | key | yaml | file) ;; *) return 1 ;; esac
  if [[ $3 != - ]]; then
    [[ $3 != *[!A-Za-z0-9._,-]* && $3 != [-,]* && $3 != *,-* && $3 != *, && $3 != *,,* ]] || return 1
    for c in $3; do [ "${#c}" -le 64 ] || return 1; done
  fi
  if [[ $4 != - ]]; then
    [[ $4 != *[!A-Za-z0-9._,-]* && $4 != ,* && $4 != *, && $4 != *,,* ]] || return 1
    for c in $4; do [[ ${#c} -le 15 && -z ${COMM_OWNER[$c]+x} ]] || return 1; done
  fi
  # shellcheck disable=SC2088 # a literal "~/", never expanded
  [[ $5 == "~/"?* && ${5:2} != *[!A-Za-z0-9._/-]* && $5 != *..* && /${5:2}/ != *//* && /${5:2}/ != */./* ]] || return 1
  [[ $6 == - || ($6 == [A-Z_]* && $6 != *[!A-Z0-9_]*) ]] || return 1
  [[ $7 == [A-Za-z0-9._]* && $7 != *[!A-Za-z0-9._/-]* && $7 != *..* && /$7/ != *//* && /$7/ != */./* ]] || return 1
  [[ $8 == - || $8 == rm-empty ]]
}

# registry_rows <file>: fills AGENTS, REG_*, COMM_OWNER and REG_BAD. One
# read of the file, no process.
registry_rows() {
  local -a lines cols
  local line n=0 c IFS=$' \t' -
  set -f # the split below meets no glob
  mapfile -t lines 2>/dev/null <"$1" || return 0
  for line in "${lines[@]}"; do
    n=$((n + 1))
    case $line in '#'* | '') continue ;; *'#'*) line=${line%%#*} ;; esac
    # shellcheck disable=SC2206 # split on blanks, globbing off
    cols=($line)
    [ "${#cols[@]}" != 0 ] || continue
    if [ "${#cols[@]}" != 8 ] || ! registry_row "${cols[@]}"; then
      REG_BAD+=("$n")
      continue
    fi
    AGENTS+=("${cols[0]}")
    REG_SHAPE[${cols[0]}]=${cols[1]}
    REG_DETECT[${cols[0]}]=${cols[2]}
    REG_COMM[${cols[0]}]=${cols[3]}
    REG_HOME[${cols[0]}]=${cols[4]}
    REG_ENV[${cols[0]}]=${cols[5]}
    REG_FILE[${cols[0]}]=${cols[6]}
    REG_FLAGS[${cols[0]}]=${cols[7]}
    [ "${cols[3]}" = - ] && continue
    IFS=,
    for c in ${cols[3]}; do COMM_OWNER[$c]=${cols[0]}; done
    IFS=$' \t'
  done
}
