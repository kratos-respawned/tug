#!/bin/zsh
# Usage: DOCKER_CONTEXT=orbstack PROJ_SET=small|large ./05_bindmount.sh [runs]
# npm ci and full recursive reads: bind mount from the Mac vs named volume vs native Mac.
# npm cache lives in a named volume (tugbench-npmcache) for containers and ~/.npm natively,
# both warmed before timing, and npm runs with --prefer-offline so network barely matters.
# Times are measured inside the container, so container start is excluded.
source ${0:A:h}/lib.sh
runs=${1:-3}
bench=${0:A:h:h}
set_name=${PROJ_SET:-small}
proj=$bench/tmp/proj-$set_name
img=${NODE_IMAGE:-node:24}
npmflags="--prefer-offline --no-audit --no-fund --loglevel=error"

mkdir -p $proj
cat > $proj/package.json <<'EOF'
{
  "name": "tugbench-proj",
  "version": "1.0.0",
  "private": true,
  "dependencies": {
    "express": "^4.21.0",
    "lodash": "^4.17.21",
    "axios": "^1.7.0",
    "pg": "^8.13.0"
  },
  "devDependencies": {
    "typescript": "^5.6.0",
    "eslint": "^8.57.0",
    "@typescript-eslint/parser": "^7.18.0",
    "@typescript-eslint/eslint-plugin": "^7.18.0",
    "jest": "^29.7.0",
    "ts-jest": "^29.2.0",
    "@types/node": "^22.0.0",
    "@types/express": "^4.17.21",
    "prettier": "^3.3.0",
    "webpack": "^5.95.0",
    "webpack-cli": "^5.1.4",
    "@babel/core": "^7.25.0",
    "@babel/preset-env": "^7.25.0"
  }
}
EOF
if [[ $set_name == large ]]; then
  (cd $proj && node -e '
    const fs = require("fs"); const p = JSON.parse(fs.readFileSync("package.json"));
    Object.assign(p.dependencies, { next: "^14.2.0", react: "^18.3.0", "react-dom": "^18.3.0",
      "@aws-sdk/client-s3": "^3.650.0", "@nestjs/core": "^10.4.0", "@nestjs/common": "^10.4.0",
      "@nestjs/platform-express": "^10.4.0", typeorm: "^0.3.20", "@mui/material": "^6.1.0",
      "@emotion/react": "^11.13.0", "@emotion/styled": "^11.13.0", googleapis: "^144.0.0",
      "firebase-admin": "^12.5.0", rxjs: "^7.8.0" });
    Object.assign(p.devDependencies, { vite: "^5.4.0", "@storybook/react": "^8.3.0", sass: "^1.79.0" });
    fs.writeFileSync("package.json", JSON.stringify(p, null, 2));')
fi
[[ -f $proj/package-lock.json ]] || (cd $proj && npm install --package-lock-only --no-audit --no-fund --loglevel=error)

docker pull -q $img >/dev/null
docker volume create tugbench-npmcache >/dev/null
docker volume rm tugbench-app >/dev/null 2>&1; docker volume create tugbench-app >/dev/null

timed='s=$(date +%s.%N); "$@" >/dev/null 2>&1; rc=$?; e=$(date +%s.%N); echo "$(awk "BEGIN{print $e - $s}") rc=$rc"'
crun() { docker run --rm --name tugbench-npm -v tugbench-npmcache:/root/.npm "$@"; }

# Warm the container npm cache and the native cache once (not timed).
crun -v tugbench-app:/app -v $proj:/src:ro -w /app $img \
  sh -c 'cp /src/package.json /src/package-lock.json /app/ && npm ci '"$npmflags"' >/dev/null'
(cd $proj && rm -rf node_modules && npm ci $=npmflags >/dev/null && rm -rf node_modules)

echo "== npm ci"
for i in $(seq 1 $runs); do
  rm -rf $proj/node_modules
  echo "bind $(crun -v $proj:/app -w /app $img sh -c "$timed" _ npm ci $=npmflags)"
  crun -v tugbench-app:/app -w /app $img rm -rf /app/node_modules
  echo "volume $(crun -v tugbench-app:/app -w /app $img sh -c "$timed" _ npm ci $=npmflags)"
  if command -v npm >/dev/null; then
    rm -rf $bench/tmp/native && mkdir -p $bench/tmp/native && cp $proj/package*.json $bench/tmp/native/
    line=$(cd $bench/tmp/native && timeit x npm ci $=npmflags)
    echo "native ${${(s: :)line}[2]} ${${(s: :)line}[3]}"
  fi
done

echo "== file count in node_modules: $(find $proj/node_modules -type f | wc -l | tr -d ' ') files, $(du -sh $proj/node_modules | cut -f1)"

echo "== recursive read (warm cache)"
for i in $(seq 1 $runs); do
  for where in bind volume; do
    [[ $where == bind ]] && mnt="$proj:/app" || mnt="tugbench-app:/app"
    echo "find_$where $(crun -v $mnt -w /app $img sh -c "$timed" _ sh -c 'find . -type f | wc -l')"
    echo "tar_$where $(crun -v $mnt -w /app $img sh -c "$timed" _ sh -c 'tar cf - node_modules | wc -c')"
  done
  line=$(cd $proj && timeit x sh -c 'find . -type f | wc -l'); echo "find_native ${${(s: :)line}[2]}"
  line=$(cd $proj && timeit x sh -c 'tar cf - node_modules | wc -c'); echo "tar_native ${${(s: :)line}[2]}"
done
