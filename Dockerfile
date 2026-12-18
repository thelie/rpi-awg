FROM golang:1.27.5-alpine3.24@sha256:73ccbb50bd7aee45389a12248d61e76f144a841429551fd6208201b535b09868 AS builder
RUN apk add --no-cache git make gcc musl-dev linux-headers bash
WORKDIR /src
ADD https://github.com/amnezia-vpn/amneziawg-go.git#08fe3d33bbb116be09a6183d02609311b8b0c9e8 /src/go/
ADD https://github.com/amnezia-vpn/amneziawg-tools.git#ee0f0a9aa34ff0a0da4b3433b9512781cfe02843 /src/tools/
COPY docs/amneziawg-go-20261214.patch /tmp/dependencies.patch
WORKDIR /src/go
ENV GOTOOLCHAIN=local
RUN git apply --check /tmp/dependencies.patch && git apply /tmp/dependencies.patch && \
    go mod download && go mod verify && \
    CGO_ENABLED=0 go build -mod=readonly -trimpath -buildvcs=false -o /amneziawg-go . && \
    case "$(go env GOARCH)" in \
      arm64) hash=7dc327fcd4a294cd5576c2db837071009eed6cf52c01489fc515f27b4f666d70 ;; \
      amd64) hash=66664ee54107d4b637bbb1fca547240d5791909ba3d4756081bef5378f30aa7f ;; \
      *) exit 1 ;; \
    esac && echo "$hash  /amneziawg-go" | sha256sum -c -
WORKDIR /src/tools/src
RUN make && make install DESTDIR=/tools WITH_WGQUICK=yes

FROM alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf
RUN apk upgrade --no-cache && apk add --no-cache iptables iproute2 bash curl ipset
COPY --from=builder /amneziawg-go /usr/bin/amneziawg-go
COPY --from=builder /tools/usr/bin/awg /tools/usr/bin/awg-quick /usr/bin/
COPY scripts/ /scripts/
RUN chmod +x /scripts/*.sh
ENTRYPOINT ["/scripts/entrypoint.sh"]
