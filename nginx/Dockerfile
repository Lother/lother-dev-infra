FROM alpine:3.24

LABEL org.opencontainers.image.description="Minimal nginx built from source with OpenSSL and headers-more"

ARG NGINX_VERSION=1.31.8
ARG OPENSSL_VERSION=4.1.0
ARG HEADERS_MORE_VERSION=0.41
# Signing keys published by the nginx team; the tarball must carry a valid signature from one of them
ARG NGINX_SIGNING_KEYS="pluknet arut sb thresh"

ENV NGINX_VERSION=${NGINX_VERSION}
ENV SOURCE_DIR=/usr/src

RUN set -eux \
	&& CONFIG="\
		--prefix=/etc/nginx \
		--sbin-path=/usr/sbin/nginx \
		--modules-path=/usr/lib/nginx/modules \
		--conf-path=/etc/nginx/nginx.conf \
		--error-log-path=/var/log/nginx/error.log \
		--http-log-path=/var/log/nginx/access.log \
		--pid-path=/var/run/nginx.pid \
		--lock-path=/var/run/nginx.lock \
		--http-client-body-temp-path=/var/cache/nginx/client_temp \
		--http-proxy-temp-path=/var/cache/nginx/proxy_temp \
		--user=nginx \
		--group=nginx \
		--with-http_ssl_module \
		--with-http_v2_module \
		--with-http_v3_module \
		--with-http_stub_status_module \
		--with-threads \
		--with-compat \
		--with-pcre-jit \
		--without-http_ssi_module \
		--without-http_charset_module \
		--without-http_userid_module \
		--without-http_autoindex_module \
		--without-http_geo_module \
		--without-http_split_clients_module \
		--without-http_referer_module \
		--without-http_fastcgi_module \
		--without-http_uwsgi_module \
		--without-http_scgi_module \
		--without-http_grpc_module \
		--without-http_memcached_module \
		--without-http_empty_gif_module \
		--without-http_browser_module \
		--without-http_mirror_module \
		--without-http_auth_basic_module \
		--add-module=${SOURCE_DIR}/headers-more-nginx-module-${HEADERS_MORE_VERSION} \
		--with-openssl=${SOURCE_DIR}/openssl-${OPENSSL_VERSION} \
		--with-openssl-opt=--openssldir=/etc/ssl \
	" \
	&& addgroup -S nginx \
	&& adduser -D -S -h /var/cache/nginx -s /sbin/nologin -G nginx nginx \
	&& apk add --no-cache --virtual .build-deps \
		gcc \
		libc-dev \
		make \
		perl \
		pcre2-dev \
		zlib-dev \
		linux-headers \
		curl \
		gnupg \
	&& mkdir -p "$SOURCE_DIR" \
	&& cd "$SOURCE_DIR" \
	\
	# nginx source + GPG signature check
	&& curl -fsSL "https://nginx.org/download/nginx-${NGINX_VERSION}.tar.gz" -o nginx.tar.gz \
	&& curl -fsSL "https://nginx.org/download/nginx-${NGINX_VERSION}.tar.gz.asc" -o nginx.tar.gz.asc \
	&& export GNUPGHOME="$(mktemp -d)" \
	&& for key in $NGINX_SIGNING_KEYS; do \
		curl -fsSL "https://nginx.org/keys/${key}.key" | gpg --batch --import || true; \
	done \
	&& gpg --batch --verify nginx.tar.gz.asc nginx.tar.gz \
	&& gpgconf --kill all \
	&& rm -rf "$GNUPGHOME" nginx.tar.gz.asc \
	&& tar -xzf nginx.tar.gz \
	&& rm nginx.tar.gz \
	\
	# OpenSSL source + SHA256 check
	&& curl -fsSL "https://github.com/openssl/openssl/releases/download/openssl-${OPENSSL_VERSION}/openssl-${OPENSSL_VERSION}.tar.gz" -o openssl.tar.gz \
	&& curl -fsSL "https://github.com/openssl/openssl/releases/download/openssl-${OPENSSL_VERSION}/openssl-${OPENSSL_VERSION}.tar.gz.sha256" -o openssl.tar.gz.sha256 \
	&& echo "$(awk '{print $1}' openssl.tar.gz.sha256)  openssl.tar.gz" | sha256sum -c - \
	&& tar -xzf openssl.tar.gz \
	&& rm openssl.tar.gz openssl.tar.gz.sha256 \
	\
	# Third-party module
	&& curl -fsSL "https://github.com/openresty/headers-more-nginx-module/archive/v${HEADERS_MORE_VERSION}.tar.gz" | tar -xz \
	\
	# Build
	&& cd "$SOURCE_DIR/nginx-${NGINX_VERSION}" \
	&& ./configure $CONFIG \
	&& make -j"$(getconf _NPROCESSORS_ONLN)" \
	&& make install \
	&& rm -rf /etc/nginx/html/ \
	&& mkdir /etc/nginx/conf.d/ \
	&& mkdir -p /usr/share/nginx/html/ \
	&& install -m644 html/index.html /usr/share/nginx/html/ \
	&& install -m644 html/50x.html /usr/share/nginx/html/ \
	&& strip /usr/sbin/nginx \
	&& cd / \
	&& rm -rf "$SOURCE_DIR" \
	\
	# Runtime libraries the binary links against (pcre2, zlib, ...)
	&& runDeps="$( \
		scanelf --needed --nobanner --format '%n#p' /usr/sbin/nginx \
			| tr ',' '\n' \
			| sort -u \
			| awk 'system("[ -e /usr/local/lib/" $1 " ]") == 0 { next } { print "so:" $1 }' \
	)" \
	&& apk add --no-cache --virtual .nginx-rundeps $runDeps \
	&& apk del .build-deps \
	&& apk add --no-cache tzdata \
	&& ln -sf /dev/stdout /var/log/nginx/access.log \
	&& ln -sf /dev/stderr /var/log/nginx/error.log \
	&& nginx -V

# nginx.conf, sites.d/ and certificates are mounted at runtime (docker run -v ...)

EXPOSE 80 443 443/udp

STOPSIGNAL SIGQUIT

CMD ["nginx", "-g", "daemon off;"]
