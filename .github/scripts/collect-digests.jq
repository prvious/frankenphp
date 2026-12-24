# Slurp the batches once. Tests and tagging consume the same target/platform map.
[ $variants[] as $variant | $platforms[] | ["runner-\($variant)", .] ] as $expected
| if all(.[]; type == "array" and length > 0) then add
    else error("Expected a non-empty array of digests in each batch") end
| if ($expected | length) == 0 or (map([.target, .platform]) | sort) != ($expected | sort)
    then error("Expected exactly one digest for every selected target and platform")
    else . end
| if all(.[]; .digest | type == "string" and test("^sha256:[0-9a-f]{64}\\z"))
    then . else error("Invalid image digest") end
| if any(group_by(.target)[]; (map(.digest) | unique | length) != length)
    then error("Platforms of the same target must have distinct digests")
    else . end
| reduce .[] as $image ({}; .[$image.target][$image.platform] = $image.digest)
