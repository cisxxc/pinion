#!/bin/bash
# After a stable version is out: brings it into beta, and raises beta's version if it was the same one. Run by Publish, on stable.
set -euo pipefail
project=App/Pinion.xcodeproj/project.pbxproj
version() { grep -m1 -oE 'MARKETING_VERSION = [0-9.]+' | cut -d' ' -f3; }
stable=$(version < $project)
from=$(git rev-parse HEAD)
git fetch -q origin beta
beta=$(git show origin/beta:$project | version)
git checkout -q -B beta origin/beta
if ! git merge --no-edit -q -m "Bring stable into beta" "$from"; then
    # They always differ in the version, and beta keeps its own. Anything else takes someone to look at it.
    [ "$(git diff --name-only --diff-filter=U)" = $project ] || { git merge --abort; exit 1; }
    git show "origin/beta:$project" > $project
    git add $project
    git commit -q --no-edit
fi
if [ "$beta" = "$stable" ]; then
    IFS=. read -r major minor _ <<< "$stable"
    next=$major.$((minor + 1)).0
    sed -i.old "s/MARKETING_VERSION = $stable;/MARKETING_VERSION = $next;/" $project && rm $project.old
    git commit -qam "Start on $next"
fi
git push -q origin HEAD:beta
echo "beta is $(version < $project) now"
