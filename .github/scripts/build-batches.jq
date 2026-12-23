# One Bake invocation shares the base layers of the selected targets.
def base: sub("-(dev|prod)$"; "");
group_by(base) | map({name: (.[0] | base), targets: map("runner-" + .)})
