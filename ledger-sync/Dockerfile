# Silvermyst Ledger guild server.
#   docker build -t silvermyst-ledger ledger-sync
FROM golang:1.24-alpine AS build
WORKDIR /src
COPY go.mod ./
COPY . .
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/ledger-server ./cmd/ledger-server \
 && mkdir -p /out/data

FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /out/ledger-server /ledger-server
COPY --from=build --chown=nonroot:nonroot /out/data /data
ENV LEDGER_ADDR=:8080 LEDGER_DATA=/data
VOLUME /data
EXPOSE 8080
USER nonroot
HEALTHCHECK --interval=30s --timeout=5s CMD ["/ledger-server", "healthcheck"]
ENTRYPOINT ["/ledger-server"]
CMD ["serve"]
