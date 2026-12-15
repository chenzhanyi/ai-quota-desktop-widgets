FROM node:22-alpine
WORKDIR /app
COPY relay.mjs crypto-e2ee.mjs web-auth.mjs ./
COPY web ./web
ENV HOST=0.0.0.0
ENV PORT=8787
ENV DATA_FILE=/data/relay-state.json
VOLUME ["/data"]
EXPOSE 8787
CMD ["node", "relay.mjs"]
