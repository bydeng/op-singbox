# Merge the managed parts of a new public config template into a live config.
#
# Input ($old) is the previously installed /etc/singbox/config.example.json,
# which identifies managed outbounds/rules. Everything private (providers,
# provider credentials, secrets, API endpoints, certificate/ntp/log settings)
# is kept from the live config. Custom outbounds/rules added by the operator
# are appended after the managed template entries.
#
# Options:
#   --slurpfile new <new-template.json>
#   --slurpfile old <installed-template.json>
#   --arg rules_dir <runtime local rule cache dir>
#   --argjson local_mode 1|0
. as $live
| ($old[0] // {}) as $prev
| ($new[0] // {}) as $tpl
| ($live.outbounds // []) as $liveOutbounds
| ($prev.outbounds // []) as $prevOutbounds
| ($tpl.outbounds // []) as $tplOutbounds
| ([$prevOutbounds[].tag]) as $prevTags
| ([$tplOutbounds[].tag]) as $tplTags
| ($tplOutbounds | map(
	. as $o
	| if (($o | has("providers")) and (($o.providers | type) == "array")) then
		([$liveOutbounds[]? | select(.tag == $o.tag) | .providers | select(type == "array")]) as $providerMatches
		| (if ($providerMatches | length) > 0 then $providerMatches[0] else null end) as $liveProviders
		| if $liveProviders != null then
			$o.providers = $liveProviders
		else
			# A newly introduced provider-backed group gets all current
			# providers; a fresh config with no providers stays empty.
			$o.providers = [$live.providers[]?.tag]
		end
	else
		$o
	end
)) as $managedOutbounds
| ([$liveOutbounds[]? | . as $lo
	| select((($prevTags | index($lo.tag)) == null) and (($tplTags | index($lo.tag)) == null))]) as $customOutbounds

| ($live.route // {}) as $liveRoute
| ($prev.route // {}) as $prevRoute
| ($tpl.route // {}) as $tplRoute
| ($live.dns // {}) as $liveDns
| ($prev.dns // {}) as $prevDns
| ($tpl.dns // {}) as $tplDns
| ($prevRoute.rules // []) as $oldRules
| ($tplRoute.rules // []) as $newRules
| ([($liveRoute.rules // [])[] | . as $r
	| select((($oldRules | index($r)) == null) and (($newRules | index($r)) == null))]) as $customRules
| ($prevDns.rules // []) as $oldDnsRules
| ($tplDns.rules // []) as $newDnsRules
| ([($liveDns.rules // [])[] | . as $r
	| select((($oldDnsRules | index($r)) == null) and (($newDnsRules | index($r)) == null))]) as $customDnsRules

| ($prevRoute.rule_set // []) as $oldRuleSets
| ($tplRoute.rule_set // []) as $newRuleSets
| ([$oldRuleSets[] | .tag | if type == "array" then .[] else . end]) as $oldRuleTags
| ([$newRuleSets[] | .tag | if type == "array" then .[] else . end]) as $newRuleTags
| ([($liveRoute.rule_set // [])[] | . as $r
	| ([$r.tag | if type == "array" then .[] else . end]) as $tags
	| select(([$tags[] | . as $tag
		| select((($oldRuleTags | index($tag)) == null) and (($newRuleTags | index($tag)) == null))] | length) == ($tags | length))]) as $customRuleSets
| ($newRuleSets | map(
	. as $r
	| ($r.format // (if (($r.url // "") | endswith(".srs")) then "binary" else "source" end)) as $fmt
	| if ($local_mode == 1) and ($r.type == "remote") then
		($r
			| .type = "local"
			| .format = $fmt
			| .path = ($rules_dir + "/"
				+ (if (.tag | type) == "array" then "{tag}" else .tag end)
				+ (if $fmt == "binary" then ".srs" else ".json" end))
			| del(.url, .initial_path, .http_client, .update_interval, .download_detour))
	else
		$r
	end
)) as $managedRuleSets

| $live
| .outbounds = ($managedOutbounds + $customOutbounds)
| .route = (($liveRoute + ($tplRoute | del(.rules, .rule_set)))
	| .rules = ($newRules + $customRules)
	| .rule_set = ($managedRuleSets + $customRuleSets))
| .dns.rules = ($newDnsRules + $customDnsRules)
