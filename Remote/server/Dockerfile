FROM node:22-alpine
WORKDIR /app
RUN mkdir -p /data && chown node:node /data && chmod 700 /data
COPY relay.mjs crypto-e2ee.mjs web-auth.mjs ./
COPY web ./web
ENV HOST=0.0.0.0
ENV PORT=8787
ENV DATA_FILE=/data/relay-state.json
VOLUME ["/data"]
USER node
EXPOSE 8787
CMD ["node", "relay.mjs"]
