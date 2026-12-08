FROM golang:1.26.9-bookworm AS build
WORKDIR /src
COPY go.mod main.go ./
RUN CGO_ENABLED=0 go build -o /provider .

FROM alpine:3.22
RUN addgroup -g 1000 app && adduser -D -u 1000 -G app app
COPY --from=build /provider /provider
USER 1000:1000
ENTRYPOINT ["/provider"]
