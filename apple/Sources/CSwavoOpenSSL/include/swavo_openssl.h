#ifndef SWAVO_OPENSSL_H
#define SWAVO_OPENSSL_H

/* Linux TLS backend for the SWAVO Swift core. Mirrors what JCA (Kotlin) and
 * SslStream (.NET) do: mutual TLS with self-signed device certificates. Certificate
 * pinning is done by SwavoCore on the peer certificate DER, not by OpenSSL. */
#ifdef __linux__

#ifdef __cplusplus
extern "C" {
#endif

typedef struct swavo_tls_ctx swavo_tls_ctx;
typedef struct swavo_tls_conn swavo_tls_conn;

/* is_server: 1 = server (cert required from the client), 0 = client. PEM cert + PEM PKCS#8 key. */
swavo_tls_ctx *swavo_tls_ctx_new(int is_server, const char *cert_pem, const char *key_pem, char **err);
void swavo_tls_ctx_free(swavo_tls_ctx *ctx);

/* Binds 0.0.0.0:port with reuseaddr and listens. Returns fd or -1. */
int swavo_tcp_listen(int port, char **err);
/* Unblocks accept() and closes the listen socket. */
void swavo_tcp_close_listen(int fd);

/* Blocks in accept() until a connection arrives. Returns NULL when the listen socket is closed. */
swavo_tls_conn *swavo_tls_accept(swavo_tls_ctx *ctx, int listen_fd, int handshake_timeout_ms, char **err);

/* Blocking connect + TLS handshake with a timeout. */
swavo_tls_conn *swavo_tls_connect(swavo_tls_ctx *ctx, const char *host, int port, int timeout_ms, char **err);

/* Returns bytes read (>0), 0 on EOF, -1 on error/timeout. */
int swavo_tls_read(swavo_tls_conn *c, void *buf, int len);
/* Writes the whole buffer. Returns 0 on success, -1 on error. */
int swavo_tls_write(swavo_tls_conn *c, const void *buf, int len);
/* Copies the peer certificate DER into a malloc'd buffer. Returns 0 on success. */
int swavo_tls_peer_cert(swavo_tls_conn *c, unsigned char **out, int *out_len);
/* Writes the peer IP address (no port) into buf. Returns 0 on success. */
int swavo_tls_peer_addr(swavo_tls_conn *c, char *buf, int len);
/* Unblocks any reader/writer without freeing TLS state. */
void swavo_tls_shutdown(swavo_tls_conn *c);
/* Frees TLS state and closes the socket. Call once, after readers/writers stopped. */
void swavo_tls_free(swavo_tls_conn *c);
/* 0 = no timeout, otherwise read/write timeout in milliseconds. */
void swavo_tls_set_timeout(swavo_tls_conn *c, int ms);
void swavo_free_err(char *err);

/* 3DES-CBC encryption with PKCS#7 padding (used by the PKCS#12 writer for identity export).
 * out must have room for in_len + 16 bytes. Returns 0 on success. */
int swavo_3des_cbc_encrypt(const unsigned char *key24, const unsigned char *iv8,
                           const unsigned char *in, int in_len, unsigned char *out, int *out_len);

#ifdef __cplusplus
}
#endif

#endif /* __linux__ */
#endif /* SWAVO_OPENSSL_H */
