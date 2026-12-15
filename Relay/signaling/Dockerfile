FROM golang:1.22-alpine AS build
WORKDIR /src
COPY go.mod ./
RUN go mod tidy
COPY . .
RUN CGO_ENABLED=0 go build -o /out/signaling .

FROM gcr.io/distroless/static-debian12
COPY --from=build /out/signaling /signaling
EXPOSE 8080
ENTRYPOINT ["/signaling"]
