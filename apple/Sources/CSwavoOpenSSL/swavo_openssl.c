#ifdef __linux__
#include "swavo_openssl.h"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/types.h>
#include <unistd.h>

#include <openssl/bio.h>
#include <openssl/err.h>
#include <openssl/pem.h>
#include <openssl/ssl.h>
#include <openssl/x509.h>

struct swavo_tls_ctx {
    SSL_CTX *ctx;
    int is_server;
};

struct swavo_tls_conn {
    SSL *ssl;
    int fd;
    int shut;
};

static void set_err(char **err, const char *fmt, ...) {
    if (!err) return;
    char buf[512];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    *err = strdup(buf);
}

void swavo_free_err(char *err) {
    free(err);
}

static void set_timeouts(int fd, int ms) {
    struct timeval tv;
    tv.tv_sec = ms / 1000;
    tv.tv_usec = (ms % 1000) * 1000;
    if (ms <= 0) {
        tv.tv_sec = 0;
        tv.tv_usec = 0;
    }
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
}

/* SWAVO pins certificates itself (by SHA-256 of the DER against the paired record during the
 * link handshake). OpenSSL only has to accept the self-signed chain here. */
static int verify_accept(int preverify_ok, X509_STORE_CTX *store) {
    (void)preverify_ok;
    (void)store;
    return 1;
}

static char *bio_to_string(BIO *bio) {
    char *data = NULL;
    long len = BIO_get_mem_data(bio, &data);
    if (len <= 0 || !data) return NULL;
    char *out = (char *)malloc((size_t)len + 1);
    if (!out) return NULL;
    memcpy(out, data, (size_t)len);
    out[len] = '\0';
    return out;
}

swavo_tls_ctx *swavo_tls_ctx_new(int is_server, const char *cert_pem, const char *key_pem, char **err) {
    swavo_tls_ctx *c = (swavo_tls_ctx *)calloc(1, sizeof(swavo_tls_ctx));
    if (!c) {
        set_err(err, "out of memory");
        return NULL;
    }
    c->is_server = is_server;
    c->ctx = SSL_CTX_new(is_server ? TLS_server_method() : TLS_client_method());
    if (!c->ctx) {
        set_err(err, "SSL_CTX_new failed");
        free(c);
        return NULL;
    }
    SSL_CTX_set_min_proto_version(c->ctx, TLS1_2_VERSION);
    SSL_CTX_set_options(c->ctx, SSL_OP_NO_COMPRESSION);

    BIO *cbio = BIO_new_mem_buf(cert_pem, -1);
    X509 *cert = cbio ? PEM_read_bio_X509(cbio, NULL, NULL, NULL) : NULL;
    BIO_free(cbio);
    if (!cert || SSL_CTX_use_certificate(c->ctx, cert) != 1) {
        set_err(err, "cannot load certificate");
        if (cert) X509_free(cert);
        SSL_CTX_free(c->ctx);
        free(c);
        return NULL;
    }
    X509_free(cert);

    BIO *kbio = BIO_new_mem_buf(key_pem, -1);
    EVP_PKEY *pkey = kbio ? PEM_read_bio_PrivateKey(kbio, NULL, NULL, NULL) : NULL;
    BIO_free(kbio);
    if (!pkey || SSL_CTX_use_PrivateKey(c->ctx, pkey) != 1 || SSL_CTX_check_private_key(c->ctx) != 1) {
        set_err(err, "cannot load private key");
        if (pkey) EVP_PKEY_free(pkey);
        SSL_CTX_free(c->ctx);
        free(c);
        return NULL;
    }
    EVP_PKEY_free(pkey);

    if (is_server) {
        SSL_CTX_set_verify(c->ctx, SSL_VERIFY_PEER | SSL_VERIFY_FAIL_IF_NO_PEER_CERT, verify_accept);
    } else {
        SSL_CTX_set_verify(c->ctx, SSL_VERIFY_PEER, verify_accept);
    }
    ERR_clear_error();
    return c;
}

void swavo_tls_ctx_free(swavo_tls_ctx *ctx) {
    if (!ctx) return;
    if (ctx->ctx) SSL_CTX_free(ctx->ctx);
    free(ctx);
}

int swavo_tcp_listen(int port, char **err) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) {
        set_err(err, "socket: %s", strerror(errno));
        return -1;
    }
    int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_ANY);
    addr.sin_port = htons((uint16_t)port);
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
        set_err(err, "bind %d: %s", port, strerror(errno));
        close(fd);
        return -1;
    }
    if (listen(fd, 16) < 0) {
        set_err(err, "listen: %s", strerror(errno));
        close(fd);
        return -1;
    }
    return fd;
}

static swavo_tls_conn *finish_accept(swavo_tls_ctx *ctx, int fd, int timeout_ms, char **err) {
    int one = 1;
    setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
    set_timeouts(fd, timeout_ms);
    swavo_tls_conn *c = (swavo_tls_conn *)calloc(1, sizeof(swavo_tls_conn));
    if (!c) {
        set_err(err, "out of memory");
        close(fd);
        return NULL;
    }
    c->fd = fd;
    c->ssl = SSL_new(ctx->ctx);
    if (!c->ssl) {
        set_err(err, "SSL_new failed");
        close(fd);
        free(c);
        return NULL;
    }
    SSL_set_fd(c->ssl, fd);
    int r = SSL_accept(c->ssl);
    if (r != 1) {
        unsigned long e = ERR_get_error();
        char ebuf[256] = "handshake failed";
        if (e) ERR_error_string_n(e, ebuf, sizeof(ebuf));
        set_err(err, "tls accept: %s", ebuf);
        SSL_free(c->ssl);
        close(fd);
        free(c);
        return NULL;
    }
    set_timeouts(fd, 0);
    ERR_clear_error();
    return c;
}

swavo_tls_conn *swavo_tls_accept(swavo_tls_ctx *ctx, int listen_fd, int handshake_timeout_ms, char **err) {
    for (;;) {
        int fd = accept(listen_fd, NULL, NULL);
        if (fd < 0) return NULL;
        swavo_tls_conn *c = finish_accept(ctx, fd, handshake_timeout_ms, err);
        if (c) return c;
        /* one bad client must not take the listener down; keep accepting */
    }
}

void swavo_tcp_close_listen(int fd) {
    if (fd < 0) return;
    shutdown(fd, SHUT_RDWR);
    close(fd);
}

static int connect_with_timeout(const char *host, int port, int timeout_ms, char **err) {
    struct addrinfo hints;
    memset(&hints, 0, sizeof(hints));
    hints.ai_family = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;
    char portstr[16];
    snprintf(portstr, sizeof(portstr), "%d", port);
    struct addrinfo *res = NULL;
    int gai = getaddrinfo(host, portstr, &hints, &res);
    if (gai != 0 || !res) {
        set_err(err, "resolve %s: %s", host, gai_strerror(gai));
        return -1;
    }
    int fd = -1;
    for (struct addrinfo *ai = res; ai; ai = ai->ai_next) {
        fd = socket(ai->ai_family, ai->ai_socktype, ai->ai_protocol);
        if (fd < 0) continue;
        int flags = fcntl(fd, F_GETFL, 0);
        fcntl(fd, F_SETFL, flags | O_NONBLOCK);
        int r = connect(fd, ai->ai_addr, ai->ai_addrlen);
        if (r < 0 && errno == EINPROGRESS) {
            struct pollfd pfd;
            pfd.fd = fd;
            pfd.events = POLLOUT;
            int pr = poll(&pfd, 1, timeout_ms);
            if (pr > 0) {
                int soerr = 0;
                socklen_t sl = sizeof(soerr);
                getsockopt(fd, SOL_SOCKET, SO_ERROR, &soerr, &sl);
                if (soerr == 0) r = 0;
                else errno = soerr;
            } else {
                errno = ETIMEDOUT;
            }
        }
        if (r == 0) {
            fcntl(fd, F_SETFL, flags);
            break;
        }
        close(fd);
        fd = -1;
    }
    freeaddrinfo(res);
    if (fd < 0) set_err(err, "connect %s:%d: %s", host, port, strerror(errno));
    return fd;
}

swavo_tls_conn *swavo_tls_connect(swavo_tls_ctx *ctx, const char *host, int port, int timeout_ms, char **err) {
    int fd = connect_with_timeout(host, port, timeout_ms, err);
    if (fd < 0) return NULL;
    int one = 1;
    setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
    set_timeouts(fd, timeout_ms);
    swavo_tls_conn *c = (swavo_tls_conn *)calloc(1, sizeof(swavo_tls_conn));
    if (!c) {
        set_err(err, "out of memory");
        close(fd);
        return NULL;
    }
    c->fd = fd;
    c->ssl = SSL_new(ctx->ctx);
    if (!c->ssl) {
        set_err(err, "SSL_new failed");
        close(fd);
        free(c);
        return NULL;
    }
    SSL_set_fd(c->ssl, fd);
    int r = SSL_connect(c->ssl);
    if (r != 1) {
        unsigned long e = ERR_get_error();
        char ebuf[256] = "handshake failed";
        if (e) ERR_error_string_n(e, ebuf, sizeof(ebuf));
        set_err(err, "tls connect: %s", ebuf);
        SSL_free(c->ssl);
        close(fd);
        free(c);
        return NULL;
    }
    set_timeouts(fd, 0);
    ERR_clear_error();
    return c;
}

void swavo_tls_set_timeout(swavo_tls_conn *c, int ms) {
    if (!c || c->fd < 0) return;
    set_timeouts(c->fd, ms);
}

int swavo_tls_read(swavo_tls_conn *c, void *buf, int len) {
    if (!c || !c->ssl || c->shut) return -1;
    if (len <= 0) return 0;
    int n = SSL_read(c->ssl, buf, len);
    if (n > 0) return n;
    int e = SSL_get_error(c->ssl, n);
    if (e == SSL_ERROR_ZERO_RETURN) return 0;
    if (e == SSL_ERROR_WANT_READ || e == SSL_ERROR_WANT_WRITE) {
        if (c->shut) return -1;
        return -1;
    }
    if (e == SSL_ERROR_SYSCALL && (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK)) return -1;
    return -1;
}

int swavo_tls_write(swavo_tls_conn *c, const void *buf, int len) {
    if (!c || !c->ssl || c->shut) return -1;
    const unsigned char *p = (const unsigned char *)buf;
    int left = len;
    while (left > 0) {
        int n = SSL_write(c->ssl, p, left);
        if (n <= 0) return -1;
        p += n;
        left -= n;
    }
    return 0;
}

int swavo_tls_peer_cert(swavo_tls_conn *c, unsigned char **out, int *out_len) {
    if (!c || !c->ssl || !out || !out_len) return -1;
    X509 *cert = SSL_get1_peer_certificate(c->ssl);
    if (!cert) return -1;
    int len = i2d_X509(cert, NULL);
    if (len <= 0) {
        X509_free(cert);
        return -1;
    }
    unsigned char *buf = (unsigned char *)malloc((size_t)len);
    if (!buf) {
        X509_free(cert);
        return -1;
    }
    unsigned char *p = buf;
    i2d_X509(cert, &p);
    X509_free(cert);
    *out = buf;
    *out_len = len;
    return 0;
}

int swavo_tls_peer_addr(swavo_tls_conn *c, char *buf, int len) {
    if (!c || c->fd < 0 || !buf || len <= 0) return -1;
    struct sockaddr_storage ss;
    socklen_t sl = sizeof(ss);
    if (getpeername(c->fd, (struct sockaddr *)&ss, &sl) != 0) return -1;
    if (ss.ss_family == AF_INET) {
        struct sockaddr_in *sin = (struct sockaddr_in *)&ss;
        return inet_ntop(AF_INET, &sin->sin_addr, buf, (socklen_t)len) ? 0 : -1;
    }
    if (ss.ss_family == AF_INET6) {
        struct sockaddr_in6 *sin6 = (struct sockaddr_in6 *)&ss;
        /* IPv4-mapped addresses (::ffff:a.b.c.d) are reported as plain IPv4, like JCA/.NET. */
        if (IN6_IS_ADDR_V4MAPPED(&sin6->sin6_addr)) {
            struct in_addr v4;
            memcpy(&v4, &sin6->sin6_addr.s6_addr[12], 4);
            return inet_ntop(AF_INET, &v4, buf, (socklen_t)len) ? 0 : -1;
        }
        return inet_ntop(AF_INET6, &sin6->sin6_addr, buf, (socklen_t)len) ? 0 : -1;
    }
    return -1;
}

void swavo_tls_shutdown(swavo_tls_conn *c) {
    if (!c || c->shut) return;
    c->shut = 1;
    if (c->fd >= 0) shutdown(c->fd, SHUT_RDWR);
}

void swavo_tls_free(swavo_tls_conn *c) {
    if (!c) return;
    if (c->ssl) SSL_free(c->ssl);
    if (c->fd >= 0) close(c->fd);
    free(c);
}

int swavo_3des_cbc_encrypt(const unsigned char *key24, const unsigned char *iv8,
                           const unsigned char *in, int in_len, unsigned char *out, int *out_len) {
    EVP_CIPHER_CTX *ctx = EVP_CIPHER_CTX_new();
    if (!ctx) return -1;
    int len1 = 0, len2 = 0, ok = 0;
    if (EVP_EncryptInit_ex(ctx, EVP_des_ede3_cbc(), NULL, key24, iv8) == 1 &&
        EVP_EncryptUpdate(ctx, out, &len1, in, in_len) == 1 &&
        EVP_EncryptFinal_ex(ctx, out + len1, &len2) == 1) {
        *out_len = len1 + len2;
        ok = 1;
    }
    EVP_CIPHER_CTX_free(ctx);
    return ok ? 0 : -1;
}

#endif /* __linux__ */
