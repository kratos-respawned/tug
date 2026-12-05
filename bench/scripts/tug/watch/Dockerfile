FROM node:24
RUN apt-get update -qq && apt-get install -y -qq inotify-tools >/dev/null && rm -rf /var/lib/apt/lists/*
WORKDIR /tools
RUN npm install --silent chokidar@3 nodemon@3 express@4 typescript@5 && npm cache clean --force
ENV NODE_PATH=/tools/node_modules PATH=/tools/node_modules/.bin:$PATH
