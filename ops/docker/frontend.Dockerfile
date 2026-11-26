FROM node:22.20.0-bookworm-slim AS build
WORKDIR /workspace
COPY packages ./packages
COPY app/8D_hackathon_ui/package.json app/8D_hackathon_ui/package-lock.json ./app/8D_hackathon_ui/
RUN npm ci --prefix app/8D_hackathon_ui --legacy-peer-deps --no-audit --no-fund
COPY scripts/bundle-library.mjs ./scripts/bundle-library.mjs
COPY mock-data/incoming ./mock-data/incoming
COPY mock-data/clean ./mock-data/clean
COPY shared ./shared
COPY app/8D_hackathon_ui ./app/8D_hackathon_ui
ENV VITE_NT548_DEMO=true
RUN node scripts/bundle-library.mjs && npm run build --prefix app/8D_hackathon_ui

FROM alpine:3.23
RUN apk add --no-cache 'nginx>=1.28.3-r8' gettext-envsubst \
    && mkdir -p /etc/nginx/conf.d \
    && chown nginx:nginx /etc/nginx/conf.d
COPY ops/runtime/nginx.conf /etc/nginx/nginx.conf
COPY --from=build /workspace/app/8D_hackathon_ui/dist/ /usr/share/nginx/html/
COPY ops/runtime/frontend.conf.template /etc/nginx/templates/default.conf.template
COPY ops/runtime/frontend.sh /usr/local/bin/eightd-frontend
USER nginx
EXPOSE 8080
CMD ["/bin/sh", "/usr/local/bin/eightd-frontend"]
