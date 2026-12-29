#pragma once
#include "core.hpp"
#include <openssl/evp.h>
#include <openssl/ssl.h>
#include <openssl/hmac.h>
#include <openssl/kdf.h>
#include <openssl/rand.h>
#include <openssl/x509v3.h>
#include <openssl/pem.h>
#include <memory>
#include <filesystem>
#include <fstream>
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>
#include <ifaddrs.h>
#include <arpa/inet.h>
#include <set>
#include <map>

namespace pad {
namespace fs = std::filesystem;
struct FD {
    int fd;
    explicit FD(int v = -1) : fd(v) {}
    FD(const FD&) = delete;
    FD& operator=(const FD&) = delete;
    FD(FD&& other) noexcept : fd(other.fd) { other.fd = -1; }
    ~FD() {
        if (fd >= 0)
            ::close(fd);
    }
    operator int() const { return fd; }
};
inline Bytes randomBytes(size_t size) {
    Bytes b(size);
    require(RAND_bytes(b.data(), size) == 1, "Random generator failed");
    return b;
}
inline Bytes bytes(const std::string& s) {
    return Bytes(s.begin(), s.end());
}
inline Bytes operator+(Bytes a, const Bytes& b) {
    a.insert(a.end(), b.begin(), b.end());
    return a;
}
inline Bytes hash(const Bytes& b) {
    Bytes out(32);
    require(EVP_Digest(b.data(), b.size(), out.data(), nullptr, EVP_sha256(), nullptr) == 1);
    return out;
}
inline std::string deviceID(const std::string& serial) {
    char* h = g_compute_checksum_for_string(G_CHECKSUM_SHA256, serial.c_str(), serial.size());
    std::string result(h);
    g_free(h);
    return result;
}
inline Bytes mac(const Bytes& secret, const Bytes& data) {
    Bytes result(32);
    require(HMAC(EVP_sha256(), secret.data(), secret.size(), data.data(), data.size(), result.data(),
                 nullptr) != nullptr);
    return result;
}
inline Bytes sub(const Bytes& b, size_t start, size_t count = SIZE_MAX) {
    require(start <= b.size());
    return Bytes(b.begin() + start, b.begin() + start + std::min(count, b.size() - start));
}
inline bool equal(const Bytes& a, const Bytes& b) {
    return a.size() == b.size() && !a.empty() && CRYPTO_memcmp(a.data(), b.data(), b.size()) == 0;
}
inline Bytes derive(const Bytes& root, const Bytes& salt, const Bytes& info) {
    std::unique_ptr<EVP_PKEY_CTX, decltype(&EVP_PKEY_CTX_free)> ctx(
        EVP_PKEY_CTX_new_id(EVP_PKEY_HKDF, nullptr), EVP_PKEY_CTX_free);
    auto* k = ctx.get();
    Bytes key(32);
    size_t n = 32;
    require(k && EVP_PKEY_derive_init(k) > 0 && EVP_PKEY_CTX_set_hkdf_md(k, EVP_sha256()) > 0 &&
            EVP_PKEY_CTX_set1_hkdf_salt(k, salt.data(), salt.size()) > 0 &&
            EVP_PKEY_CTX_set1_hkdf_key(k, root.data(), root.size()) > 0 &&
            EVP_PKEY_CTX_add1_hkdf_info(k, info.data(), info.size()) > 0 &&
            EVP_PKEY_derive(k, key.data(), &n) > 0 && n == 32);
    return key;
}
inline Bytes cipher(bool seal, const EVP_CIPHER* algo, const Bytes& key, const Bytes& nonce,
                    const Bytes& input, const Bytes& aad = {}) {
    require(key.size() == 32 && nonce.size() == 12 && (seal || input.size() > 16));
    std::unique_ptr<EVP_CIPHER_CTX, decltype(&EVP_CIPHER_CTX_free)> ctx(EVP_CIPHER_CTX_new(),
                                                                        EVP_CIPHER_CTX_free);
    auto* c = ctx.get();
    int n = 0, m = 0;
    int len = int(input.size()) - (seal ? 0 : 16);
    Bytes result(len + 32);
    require(c && EVP_CipherInit_ex(c, algo, nullptr, key.data(), nonce.data(), seal) == 1);
    if (!aad.empty())
        require(EVP_CipherUpdate(c, nullptr, &n, aad.data(), aad.size()) == 1);
    require(EVP_CipherUpdate(c, result.data(), &n, input.data(), len) == 1);
    if (!seal)
        require(EVP_CIPHER_CTX_ctrl(c, EVP_CTRL_AEAD_SET_TAG, 16,
                                    const_cast<uint8_t*>(input.data() + len)) == 1);
    require(EVP_CipherFinal_ex(c, result.data() + n, &m) == 1 && m + n == len);
    if (seal)
        require(EVP_CIPHER_CTX_ctrl(c, EVP_CTRL_AEAD_GET_TAG, 16, result.data() + len) == 1);
    result.resize(len + (seal ? 16 : 0));
    return result;
}
inline Bytes counter(uint64_t v) {
    Bytes result(8);
    for (int i = 7; i >= 0; --i) {
        result[i] = v & 255;
        v >>= 8;
    }
    return result;
}
enum class Kind : uint8_t { Android = 1, Harmony = 2, Apple = 3 };
struct Peer {
    std::string id;
    Kind kind;
    Bytes token;
    bool operator==(const Peer& b) const { return id == b.id && kind == b.kind && equal(token, b.token); }
};
using Peers = std::map<std::string, Peer>;
struct Store {
    fs::path root;
    Peers peers;
    explicit Store(fs::path path) : root(path) {
        fs::create_directories(root);
        struct stat st{};
        require(!lstat(root.c_str(), &st) && S_ISDIR(st.st_mode) && st.st_uid == geteuid() &&
                    !chmod(root.c_str(), 0700),
                "Invalid state directory");
        for (auto& item : fs::directory_iterator(root)) {
            auto id = item.path().filename().string();
            if (id.size() != 64 || id.find_first_not_of("0123456789abcdef") != std::string::npos)
                continue;
            FD fd(open(item.path().c_str(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK));
            if (fd < 0 || fstat(fd, &st) || !S_ISREG(st.st_mode) || st.st_uid != geteuid() ||
                (st.st_mode & 077))
                continue;
            uint8_t data[50];
            auto n = read(fd, data, sizeof data);
            if ((n == 33 && (data[0] == 1 || data[0] == 2)) || (n == 49 && data[0] == 3))
                peers.emplace(id, Peer{id, Kind(data[0]), Bytes(data + 1, data + n)});
        }
    }
    void save(const Peer& p) {
        require(p.id.size() == 64 && p.id.find_first_not_of("0123456789abcdef") == std::string::npos &&
                p.token.size() == (p.kind == Kind::Apple ? 48 : 32));
        Bytes data = Bytes{uint8_t(p.kind)} + p.token;
        GError* error = nullptr;
        auto ok = g_file_set_contents_full((root / p.id).c_str(), reinterpret_cast<char*>(data.data()),
                                           data.size(), G_FILE_SET_CONTENTS_CONSISTENT, 0600, &error);
        if (error)
            g_error_free(error);
        require(ok, "Cannot save pairing");
        peers[p.id] = p;
    }
    void forget(const std::string& id) {
        if (!peers.count(id))
            return;
        require(unlink((root / id).c_str()) == 0 || errno == ENOENT, "Cannot remove pairing");
        peers.erase(id);
    }
};
struct Identity {
    std::shared_ptr<SSL_CTX> ctx;
    Bytes pin;
    std::string base64;
    explicit Identity(const fs::path& root) {
        auto path = root / "identity.pem";
        ctx.reset(SSL_CTX_new(TLS_server_method()), SSL_CTX_free);
        require(ctx && SSL_CTX_set_min_proto_version(ctx.get(), TLS1_2_VERSION));
        if (!fs::exists(path))
            create(path);
        struct stat st{};
        require(!lstat(path.c_str(), &st) && S_ISREG(st.st_mode) && st.st_uid == geteuid() &&
                !(st.st_mode & 077));
        require(SSL_CTX_use_certificate_file(ctx.get(), path.c_str(), SSL_FILETYPE_PEM) == 1 &&
                    SSL_CTX_use_PrivateKey_file(ctx.get(), path.c_str(), SSL_FILETYPE_PEM) == 1 &&
                    SSL_CTX_check_private_key(ctx.get()) == 1,
                "Cannot load TLS identity");
        X509* cert = SSL_CTX_get0_certificate(ctx.get());
        unsigned char* raw = nullptr;
        int n = i2d_X509(cert, &raw);
        require(n > 0);
        pin = hash(Bytes(raw, raw + n));
        char* text = g_base64_encode(raw, n);
        base64 = text;
        g_free(text);
        OPENSSL_free(raw);
        require(base64.size() < 1150);
    }
    static void create(const fs::path& path) {
        std::unique_ptr<EVP_PKEY, decltype(&EVP_PKEY_free)> key(EVP_EC_gen("prime256v1"), EVP_PKEY_free);
        std::unique_ptr<X509, decltype(&X509_free)> cert(X509_new(), X509_free);
        X509* x = cert.get();
        require(x && key && X509_set_version(x, 2) && X509_set_pubkey(x, key.get()));
        uint64_t serial = 0;
        require(RAND_bytes(reinterpret_cast<uint8_t*>(&serial), 8) == 1);
        require(ASN1_INTEGER_set_uint64(X509_get_serialNumber(x), serial | 1));
        require(X509_gmtime_adj(X509_getm_notBefore(x), -300) &&
                X509_gmtime_adj(X509_getm_notAfter(x), 1825L * 86400));
        require(X509_NAME_add_entry_by_txt(X509_get_subject_name(x), "CN", MBSTRING_ASC,
                                           reinterpret_cast<const unsigned char*>("bolinpad.local"), -1, -1,
                                           0));
        require(X509_set_issuer_name(x, X509_get_subject_name(x)));
        X509V3_CTX context{};
        X509V3_set_ctx(&context, x, x, nullptr, nullptr, 0);
        auto ext = [&](int nid, const std::string& v) {
            auto* a = X509V3_EXT_conf_nid(nullptr, &context, nid, v.c_str());
            require(a);
            int ok = X509_add_ext(x, a, -1);
            X509_EXTENSION_free(a);
            require(ok);
        };
        std::string names = "DNS:bolinpad.local";
        ifaddrs* addresses = nullptr;
        if (getifaddrs(&addresses) == 0) {
            int count = 0;
            for (auto p = addresses; p && count < 6; p = p->ifa_next)
                if (p->ifa_addr && p->ifa_addr->sa_family == AF_INET) {
                    auto addr = reinterpret_cast<sockaddr_in*>(p->ifa_addr)->sin_addr;
                    uint32_t ip = ntohl(addr.s_addr);
                    if ((ip >> 24) == 10 || (ip >> 20) == 0xac1 || (ip >> 16) == 0xc0a8) {
                        char str[64];
                        if (inet_ntop(AF_INET, &addr, str, sizeof str)) {
                            names += ",IP:" + std::string(str);
                            count++;
                        }
                    }
                }
            freeifaddrs(addresses);
        }
        ext(NID_subject_alt_name, names);
        ext(NID_basic_constraints, "critical,CA:TRUE,pathlen:0");
        ext(NID_key_usage, "critical,digitalSignature,keyCertSign");
        ext(NID_ext_key_usage, "serverAuth");
        ext(NID_subject_key_identifier, "hash");
        ext(NID_authority_key_identifier, "keyid:always");
        require(X509_sign(x, key.get(), EVP_sha256()) > 0);
        std::unique_ptr<BIO, decltype(&BIO_free)> out(BIO_new(BIO_s_mem()), BIO_free);
        require(out && PEM_write_bio_X509(out.get(), x) &&
                PEM_write_bio_PrivateKey(out.get(), key.get(), nullptr, nullptr, 0, nullptr, nullptr));
        char* data = nullptr;
        long n = BIO_get_mem_data(out.get(), &data);
        require(n > 0 && g_file_set_contents_full(path.c_str(), data, n, G_FILE_SET_CONTENTS_CONSISTENT,
                                                  0600, nullptr));
    }
};
inline Bytes hello(Kind type, const Peer* peer, const Identity* identity) {
    if (type == Kind::Apple)
        return peer ? Bytes{0x51} + peer->token : Bytes{0x52} + bytes("QJLX") + Bytes(44);
    if (!peer)
        return bytes("QJLX") + Bytes(64);
    require(identity && peer->token.size() == 32);
    return bytes("PAD2") + identity->pin + peer->token;
}
} // namespace pad
