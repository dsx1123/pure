#!/usr/bin/env zsh

source "${0:A:h}/test-helper.zsh"

# test-helper.zsh stubs `prompt_pure_preprompt_render` to a no-op, so psvar[24]
# composition has to be exercised in a fresh shell. Prints the resulting
# psvar[24]. $3 is unset to leave the symbol style alone, or "=<value>" to set
# it (so "=" sets an empty symbol).
prompt_pure_render_psvar24() {
	command zsh -f -c '
		source "$1" >/dev/null 2>&1
		prompt_pure_reset_prompt() { : }
		typeset -gA prompt_pure_state=(prompt "❯")
		typeset -gA prompt_pure_vcs_info=(branch "" action "" top "" pwd "")
		[[ -n $4 ]] && zstyle ":prompt:pure:environment:pyenv" symbol "${4#=}"
		typeset -g prompt_pure_pyenv_version=$2
		psvar[20]=$3
		prompt_pure_preprompt_render
		print -r -- "${psvar[24]}"
	' zsh "$1" "$2" "$3" "${4-}"
}

main() {
	zmodload -F zsh/files b:zf_rm

	local repo_root=$PWD
	local pure_path=$repo_root/pure.zsh
	local base_directory=$PWD/.ai-temporary/pure-pyenv-$$
	local clean_directory=$base_directory/clean
	local project_directory=$base_directory/project
	local nested_directory=$project_directory/deep/nested
	local shadow_directory=$project_directory/shadow
	local masked_directory=$project_directory/masked
	local sibling_directory=$base_directory/sibling
	local pyenv_root=$base_directory/pyenv-root
	local versions_directory=$pyenv_root/versions

	trap "zf_rm -rf -- ${(q)base_directory}" EXIT

	mkdir -p -- "$clean_directory" "$nested_directory" "$shadow_directory" \
		"$masked_directory" "$sibling_directory"

	# The walk goes all the way to /, so a pin on any ancestor of the repo would
	# invalidate the "nothing pinned" assertions below. Fail loudly if so.
	local ancestor=$base_directory
	while true; do
		if [[ $ancestor != $base_directory* && -f ${ancestor%/}/.python-version ]]; then
			print -u2 -- "Test environment unusable: ${ancestor%/}/.python-version exists"
			return 1
		fi
		[[ ${ancestor:h} == $ancestor ]] && break
		ancestor=${ancestor:h}
	done

	unset PYENV_VERSION
	# Point at an empty root for the whole run. Left unset, the pyvenv.cfg
	# lookup would fall back to $HOME/.pyenv and read the real virtualenvs of
	# whoever runs the suite.
	mkdir -p -- "$versions_directory"
	export PYENV_ROOT=$pyenv_root

	#
	# Prompt layout.
	#

	zstyle ':prompt:pure:environment:pyenv' show yes
	local prompt_layout=$(command zsh -fc 'source ./pure.zsh >/dev/null 2>&1; print -r -- $PROMPT')
	local before_node=${prompt_layout%%"%(21V."*}
	local before_pyenv=${prompt_layout%%"%(24V."*}
	local before_execution_time=${prompt_layout%%"%(19V."*}
	local before_suffix=${prompt_layout%%"%(23V."*}
	local before_newline=${prompt_layout%%'${prompt_newline}'*}
	local before_virtualenv=${prompt_layout%%"%(20V."*}
	if (( ${#before_node} >= ${#before_pyenv} || ${#before_pyenv} >= ${#before_execution_time} ||
		${#before_execution_time} >= ${#before_suffix} || ${#before_suffix} >= ${#before_newline} ||
		${#before_newline} >= ${#before_virtualenv} )); then
		print -u2 -- "Assertion failed: pyenv should render after the Node.js version and before the execution time"
		return 1
	fi

	#
	# Detection. Calls the checker directly and asserts on $REPLY.
	#

	local REPLY
	# Stderr is captured through a file rather than $(...), which would run the
	# checker in a subshell and leave the parent's $REPLY stale.
	local stderr_file=$base_directory/stderr

	builtin cd -q "$clean_directory"
	prompt_pure_check_pyenv_version
	assert_empty "$REPLY" "no version should be reported without a pin"

	print -r -- '3.12.8' > "$project_directory/.python-version"
	builtin cd -q "$nested_directory"
	prompt_pure_check_pyenv_version
	assert_equal "3.12.8" "$REPLY" "pin should be found by walking up from a nested directory"

	print -r -- '3.12' > "$project_directory/.python-version"
	prompt_pure_check_pyenv_version
	assert_equal "3.12" "$REPLY" "a partial version should be shown verbatim, not resolved"

	print -r -- 'aicc' > "$project_directory/.python-version"
	prompt_pure_check_pyenv_version
	assert_equal "aicc" "$REPLY" "a virtualenv name should be shown verbatim"

	print -r -- '3.12.8' > "$project_directory/.python-version"
	prompt_pure_check_pyenv_version
	assert_equal "3.12.8" "$REPLY" "a patch version should not be truncated"

	: > "$project_directory/.python-version"
	prompt_pure_check_pyenv_version
	assert_empty "$REPLY" "an empty pin file should report no version"

	print -r -- '   ' > "$project_directory/.python-version"
	prompt_pure_check_pyenv_version
	assert_empty "$REPLY" "a whitespace-only pin file should report no version"

	print -r -- $'# comment\n# another' > "$project_directory/.python-version"
	prompt_pure_check_pyenv_version
	assert_empty "$REPLY" "a comments-only pin file should report no version"

	print -r -- $'\n# comment\n\n  3.12  ' > "$project_directory/.python-version"
	prompt_pure_check_pyenv_version
	assert_equal "3.12" "$REPLY" "blank lines and comments should be skipped and the version trimmed"

	print -r -- $'3.12.8\r' > "$project_directory/.python-version"
	prompt_pure_check_pyenv_version
	assert_equal "3.12.8" "$REPLY" "a CRLF pin file should not keep the carriage return"

	print -r -- $'3.12.8\n3.10.16' > "$project_directory/.python-version"
	prompt_pure_check_pyenv_version
	assert_equal "3.12.8" "$REPLY" "only the first version of a multi-line pin should be shown"

	print -r -- '3.12.8:3.10.16' > "$project_directory/.python-version"
	prompt_pure_check_pyenv_version
	assert_equal "3.12.8" "$REPLY" "only the primary version of a colon-joined pin should be shown"

	print -rn -- '3.12.8' > "$project_directory/.python-version"
	prompt_pure_check_pyenv_version
	assert_equal "3.12.8" "$REPLY" "a pin file without a trailing newline should still be read"

	print -r -- '3.12.8 extra' > "$project_directory/.python-version"
	prompt_pure_check_pyenv_version
	assert_equal "3.12.8" "$REPLY" "only the first token of a pin line should be shown"

	print -r -- '3.12.8' > "$project_directory/.python-version"
	print -r -- '3.10.16' > "$shadow_directory/.python-version"
	builtin cd -q "$shadow_directory"
	prompt_pure_check_pyenv_version
	assert_equal "3.10.16" "$REPLY" "the nearest pin should shadow an ancestor pin"

	: > "$masked_directory/.python-version"
	builtin cd -q "$masked_directory"
	prompt_pure_check_pyenv_version
	assert_empty "$REPLY" "an empty nearest pin should mask an ancestor pin, not fall through to it"

	builtin cd -q "$nested_directory"
	PYENV_VERSION=3.10.16 prompt_pure_check_pyenv_version
	assert_equal "3.10.16" "$REPLY" "PYENV_VERSION should override the pin file"

	PYENV_VERSION= prompt_pure_check_pyenv_version
	assert_equal "3.12.8" "$REPLY" "an empty PYENV_VERSION should fall through to the pin file"

	PYENV_VERSION=system prompt_pure_check_pyenv_version
	assert_empty "$REPLY" "PYENV_VERSION=system should report no version"

	PYENV_VERSION=3.12.8:3.10.16 prompt_pure_check_pyenv_version
	assert_equal "3.12.8" "$REPLY" "only the primary version of a colon-joined PYENV_VERSION should be shown"

	print -r -- 'system' > "$project_directory/.python-version"
	prompt_pure_check_pyenv_version
	assert_empty "$REPLY" "a pin file naming system should report no version"
	print -r -- '3.12.8' > "$project_directory/.python-version"

	if (( UID != 0 )); then
		print -r -- '3.10.16' > "$sibling_directory/.python-version"
		chmod 000 -- "$sibling_directory/.python-version"
		builtin cd -q "$sibling_directory"
		REPLY=sentinel
		prompt_pure_check_pyenv_version 2> "$stderr_file"
		assert_empty "$REPLY" "an unreadable pin file should report no version"
		assert_empty "$(<$stderr_file)" "an unreadable pin file should not write to stderr"
		chmod 644 -- "$sibling_directory/.python-version"
	fi

	#
	# Appending the Python version a virtualenv was built from, read out of its
	# `pyvenv.cfg` beneath $PYENV_ROOT.
	#

	mkdir -p -- "$versions_directory/aicc" "$versions_directory/3.12.8/envs/nested" \
		"$versions_directory/tight" "$versions_directory/infoonly" "$versions_directory/crlf" \
		"$versions_directory/selfnamed"
	print -r -- $'home = /somewhere/bin\nversion = 3.12.8\nexecutable = /somewhere/bin/python3.12' \
		> "$versions_directory/aicc/pyvenv.cfg"
	print -r -- 'version=3.13.5' > "$versions_directory/tight/pyvenv.cfg"
	print -r -- 'version_info = 3.12.8.final.0' > "$versions_directory/infoonly/pyvenv.cfg"
	print -r -- $'version = 3.11.9\r' > "$versions_directory/crlf/pyvenv.cfg"
	print -r -- 'version = selfnamed' > "$versions_directory/selfnamed/pyvenv.cfg"
	print -r -- 'version = 3.10.16' > "$versions_directory/3.12.8/envs/nested/pyvenv.cfg"

	PYENV_VERSION=aicc prompt_pure_check_pyenv_version
	assert_equal "aicc|3.12.8" "$REPLY" "a virtualenv should show the Python version it was built from"

	PYENV_VERSION=3.12.8 prompt_pure_check_pyenv_version
	assert_equal "3.12.8" "$REPLY" "a plain pyenv install has no pyvenv.cfg and should not be appended to"

	PYENV_VERSION=tight prompt_pure_check_pyenv_version
	assert_equal "tight|3.13.5" "$REPLY" "a pyvenv.cfg without spaces around = should be parsed"

	PYENV_VERSION=infoonly prompt_pure_check_pyenv_version
	assert_equal "infoonly" "$REPLY" "version_info should not be mistaken for the version key"

	PYENV_VERSION=crlf prompt_pure_check_pyenv_version
	assert_equal "crlf|3.11.9" "$REPLY" "a CRLF pyvenv.cfg should not keep the carriage return"

	PYENV_VERSION=selfnamed prompt_pure_check_pyenv_version
	assert_equal "selfnamed" "$REPLY" "a version equal to the name should not be appended twice"

	PYENV_VERSION=3.12.8/envs/nested prompt_pure_check_pyenv_version
	assert_equal "3.12.8/envs/nested|3.10.16" "$REPLY" "the pyenv-virtualenv path form should be resolved"

	PYENV_VERSION=missing prompt_pure_check_pyenv_version
	assert_equal "missing" "$REPLY" "an unknown name should be shown without a Python version"

	PYENV_VERSION=../escape prompt_pure_check_pyenv_version
	assert_equal "../escape" "$REPLY" "a name containing .. should not be looked up"

	if (( UID != 0 )); then
		chmod 000 -- "$versions_directory/aicc/pyvenv.cfg"
		PYENV_VERSION=aicc prompt_pure_check_pyenv_version 2> "$stderr_file"
		assert_equal "aicc" "$REPLY" "an unreadable pyvenv.cfg should leave the name alone"
		assert_empty "$(<$stderr_file)" "an unreadable pyvenv.cfg should not write to stderr"
		chmod 644 -- "$versions_directory/aicc/pyvenv.cfg"
	fi

	#
	# Zero-fork guard. The whole point of the segment is that it never shells
	# out, so assert structurally that it cannot.
	#

	local checker_body=${functions[prompt_pure_check_pyenv_version]}
	if [[ $checker_body == *'$('* || $checker_body == *'`'* ]]; then
		print -u2 -- "Assertion failed: the pyenv check must not use command substitution, it would fork"
		return 1
	fi
	# `$HOME/.pyenv` appears as the default root, so match an invocation rather
	# than the bare word.
	if [[ $checker_body == *'command pyenv'* || $checker_body == *'$(pyenv'* ]]; then
		print -u2 -- "Assertion failed: the pyenv check must not invoke pyenv, it costs ~15ms and 8-12 forks"
		return 1
	fi

	local tasks_body=${functions[prompt_pure_async_tasks]}
	if [[ $tasks_body != *prompt_pure_check_pyenv_version* ]]; then
		print -u2 -- "Assertion failed: prompt_pure_async_tasks should call the pyenv check"
		return 1
	fi
	if [[ $tasks_body == *'$(prompt_pure_check_pyenv_version'* ]]; then
		print -u2 -- "Assertion failed: the pyenv check must not be called via command substitution, it would fork"
		return 1
	fi

	#
	# Caching.
	#

	prompt_pure_async_init() {
		:
	}

	async_worker_eval() {
		:
	}

	async_flush_jobs() {
		:
	}

	async_job() {
		:
	}

	typeset -gA prompt_pure_vcs_info=(pwd '' top '')

	integer detect_count=0
	functions[prompt_pure_check_pyenv_version_orig]=$functions[prompt_pure_check_pyenv_version]
	prompt_pure_check_pyenv_version() {
		(( ++detect_count ))
		prompt_pure_check_pyenv_version_orig "$@"
	}

	builtin cd -q "$nested_directory"
	prompt_pure_async_tasks || :
	assert_equal "3.12.8" "${prompt_pure_pyenv_version-}" "pyenv version should be set synchronously inside a pinned tree"
	assert_equal "1" "$detect_count" "the pin should be resolved on the first prompt in a pinned tree"

	prompt_pure_async_tasks || :
	assert_equal "3.12.8" "${prompt_pure_pyenv_version-}" "pyenv version should be reused when nothing changed"
	assert_equal "1" "$detect_count" "the pin should not be resolved again when nothing changed"

	print -r -- '3.9.18' > "$sibling_directory/.python-version"
	builtin cd -q "$sibling_directory"
	prompt_pure_async_tasks || :
	assert_equal "3.9.18" "${prompt_pure_pyenv_version-}" "pyenv version should be refreshed when the directory changes"
	assert_equal "2" "$detect_count" "the pin should be resolved again when the directory changes"

	PYENV_VERSION=3.10.16
	prompt_pure_async_tasks || :
	assert_equal "3.10.16" "${prompt_pure_pyenv_version-}" "pyenv version should be refreshed when PYENV_VERSION changes"
	assert_equal "3" "$detect_count" "the pin should be resolved again when PYENV_VERSION changes"
	unset PYENV_VERSION

	prompt_pure_async_tasks || :
	assert_equal "3.9.18" "${prompt_pure_pyenv_version-}" "pyenv version should be refreshed when PYENV_VERSION is unset"

	PYENV_ROOT=$base_directory/root-a
	prompt_pure_async_tasks || :
	local detect_count_before_root=$detect_count
	PYENV_ROOT=$base_directory/root-b
	prompt_pure_async_tasks || :
	assert_equal "$(( detect_count_before_root + 1 ))" "$detect_count" "the pin should be resolved again when PYENV_ROOT changes"
	PYENV_ROOT=$pyenv_root

	# Editing a pin file in place is deliberately not picked up until $PWD or
	# $PYENV_VERSION changes. Keying the cache on file contents would require
	# the directory walk the cache exists to skip, and node_version accepts the
	# same staleness for package.json. Asserted so the trade-off stays a choice.
	prompt_pure_async_tasks || :
	local detect_count_before_edit=$detect_count
	print -r -- '3.11.9' > "$sibling_directory/.python-version"
	prompt_pure_async_tasks || :
	assert_equal "3.9.18" "${prompt_pure_pyenv_version-}" "an in-place pin edit should be stale until the directory changes"
	assert_equal "$detect_count_before_edit" "$detect_count" "an in-place pin edit should not invalidate the cache"
	builtin cd -q "$base_directory"
	prompt_pure_async_tasks || :
	builtin cd -q "$sibling_directory"
	prompt_pure_async_tasks || :
	assert_equal "3.11.9" "${prompt_pure_pyenv_version-}" "an in-place pin edit should be picked up after the directory changes"

	zstyle ':prompt:pure:git' show no
	unset prompt_pure_pyenv_version
	unset prompt_pure_pyenv_cache_key
	prompt_pure_async_tasks || :
	assert_equal "3.11.9" "${prompt_pure_pyenv_version-}" "pyenv version should still be set when git integration is disabled"
	zstyle -d ':prompt:pure:git' show

	local detect_count_before_reset=$detect_count
	prompt_pure_vcs_info[pwd]=/
	prompt_pure_async_tasks || :
	assert_equal "3.11.9" "${prompt_pure_pyenv_version-}" "pyenv version should survive a git working tree state reset"
	assert_equal "$detect_count_before_reset" "$detect_count" "a git working tree state reset should not invalidate the cache"

	builtin cd -q "$clean_directory"
	prompt_pure_async_tasks || :
	assert_empty "${prompt_pure_pyenv_version-}" "pyenv version should be cleared outside a pinned tree"

	zstyle ':prompt:pure:environment:pyenv' show no
	builtin cd -q "$nested_directory"
	typeset -g prompt_pure_pyenv_version=stale
	typeset -g prompt_pure_pyenv_cache_key=stale
	prompt_pure_async_tasks || :
	assert_empty "${prompt_pure_pyenv_version-}" "pyenv version should stay disabled when the style is off"
	assert_empty "${prompt_pure_pyenv_cache_key-}" "the pyenv cache key should be cleared when the style is off"
	zstyle ':prompt:pure:environment:pyenv' show yes

	builtin cd -q "$repo_root"

	#
	# Rendering. The segment renders independently of the virtualenv slot, so an
	# active pyenv-virtualenv shows its name in both places, plus the Python
	# version here.
	#

	assert_equal "py 3.12.8" "$(prompt_pure_render_psvar24 "$pure_path" '3.12.8' '')" \
		"the version should render with the default symbol"
	assert_equal "🐍 3.12.8" "$(prompt_pure_render_psvar24 "$pure_path" '3.12.8' '' '=🐍')" \
		"a custom symbol should be used"
	assert_equal "3.12.8" "$(prompt_pure_render_psvar24 "$pure_path" '3.12.8' '' '=')" \
		"an empty symbol should render the bare version"
	assert_equal "py aicc|3.12.8" "$(prompt_pure_render_psvar24 "$pure_path" 'aicc|3.12.8' 'aicc')" \
		"the segment should still render when the virtualenv slot shows the same name"
	assert_equal "py aicc|3.12.8" "$(prompt_pure_render_psvar24 "$pure_path" 'aicc|3.12.8' '')" \
		"the segment should render when the virtualenv slot is empty"
	assert_equal "py 3.12.8" "$(prompt_pure_render_psvar24 "$pure_path" '3.12.8' 'myvenv')" \
		"an unrelated virtualenv should not affect the segment"
	assert_equal "py 3.12%n" "$(prompt_pure_render_psvar24 "$pure_path" '3.12%n' '')" \
		"a percent in the version should be passed through verbatim"

	#
	# Fingerprint. Without psvar[24] in the fingerprint the prompt would not
	# redraw when the pyenv version changes on an async cycle. The values carry
	# a "|", which is also the fingerprint's own separator, so this doubles as a
	# check that the parts are quoted before being joined.
	#

	local redraw_count
	redraw_count=$(command zsh -f -c '
		source "$1" >/dev/null 2>&1
		typeset -gA prompt_pure_state=(prompt "❯")
		typeset -gA prompt_pure_vcs_info=(branch "" action "" top "" pwd "")
		typeset -g prompt_pure_git_branch_color=242
		typeset -gi count=0
		prompt_pure_reset_prompt() { (( ++count )) }
		typeset -g prompt_pure_pyenv_version="aicc|3.12.8"
		# The precmd render prints a spacing newline, keep it out of the result.
		prompt_pure_preprompt_render precmd >/dev/null
		typeset -g prompt_pure_pyenv_version="aicc|3.12.9"
		prompt_pure_preprompt_render >/dev/null
		print -r -- $count
	' zsh "$pure_path")
	assert_equal "1" "$redraw_count" "changing the pyenv version should trigger exactly one redraw"

	print -- "pyenv tests passed"
}

main "$@"
