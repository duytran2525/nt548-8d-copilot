FROM node:22.20.0-bookworm-slim AS dependencies
WORKDIR /workspace
COPY package.json package-lock.json .npmrc ./
COPY packages ./packages
RUN npm ci --no-audit --no-fund
FROM dependencies AS source
COPY index.cds tsconfig.json tsconfig.build.json jest.config.js .cdsrc.json ./
COPY db ./db
COPY srv ./srv
COPY shared ./shared
COPY scripts ./scripts
COPY mock-data ./mock-data
COPY ops/runtime/backend.mjs ./ops/runtime/backend.mjs
COPY ops/scripts/smoke.mjs ops/scripts/report-check.mjs ./ops/scripts/

FROM source AS verify
COPY app/8D_hackathon_ui/src ./app/8D_hackathon_ui/src
COPY test-case-valid-sample.json ./
RUN npm test -- --runInBand

FROM source AS build
RUN npm run build && npm prune --omit=dev --ignore-scripts --no-audit --no-fund

FROM node:22.20.0-bookworm-slim
RUN apt-get update \
    && apt-get install -y --no-install-recommends --only-upgrade libgnutls30 perl-base \
    && rm -rf /var/lib/apt/lists/* /usr/local/lib/node_modules/npm \
    && rm -f /usr/local/bin/npm /usr/local/bin/npx
WORKDIR /app
ENV NODE_ENV=production
COPY --from=build --chown=node:node /workspace/node_modules ./node_modules
COPY --from=build --chown=node:node /workspace/package.json ./package.json
COPY --from=build --chown=node:node /workspace/gen/srv ./gen/srv
COPY --from=build --chown=node:node /workspace/db ./db
COPY --from=build --chown=node:node /workspace/srv ./srv
COPY --from=build --chown=node:node /workspace/ops/runtime/backend.mjs ./ops/runtime/backend.mjs
COPY --from=build --chown=node:node /workspace/ops/scripts/ ./ops/scripts/
COPY --chown=node:node ops/scripts/create-demo-report.mjs ./ops/scripts/create-demo-report.mjs
COPY --chown=node:node test-case-valid-sample.json ./test-case-valid-sample.json
USER node
EXPOSE 4008
CMD ["node", "/app/ops/runtime/backend.mjs", "serve"]
