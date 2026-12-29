#pragma once
#include "security.hpp"

namespace pad {
struct MobileRadio {
    Peer peer{};
    Bytes proof, key, packet;
    uint64_t sequence = 0;
    double until = 0;
    void begin(const Peer& p, const Bytes& hello, double t) {
        require(p.kind != Kind::Apple && hello.size() == 17 && hello.front() == 1);
        *this = {};
        peer = p;
        until = t + 8;
        Bytes server = randomBytes(16), challenge = sub(hello, 1) + server;
        proof = server + sub(mac(p.token, bytes("pad1-auth") + challenge), 0, 16);
        key = mac(p.token, bytes("pad1-data") + challenge);
    }
    std::vector<Frame> take(const Bytes& data, double t) {
        require(t < until && data.size() > 1 && (data[0] == 2 || data[0] == 3) && sequence < UINT32_MAX);
        if (packet.empty())
            until = t + 2;
        packet = packet + sub(data, 1);
        require(packet.size() <= 88);
        if (data[0] == 2) {
            require(packet.size() < 88);
            return {};
        }
        require(packet.size() >= 25 && (packet.size() - 16) % 9 == 0);
        auto clear = cipher(false, EVP_aes_256_gcm(), key, Bytes(4) + counter(sequence), packet);
        std::vector<Frame> frames;
        Framer stream;
        stream.feed(clear.data(), clear.size(), [&](Frame f) { frames.push_back(f); });
        ++sequence;
        packet.clear();
        until = t + 8;
        return frames;
    }
};
struct AppleRadio {
    Peer peer{};
    Bytes offer, rx, tx, partial;
    const Bytes context = bytes("minipadtouch/v1/ble/");
    uint64_t sent = 0, received = 0;
    size_t index = 0;
    double until = 0, beat = 0;
    Bytes tag(int domain, const Bytes& b) const {
        return mac(sub(peer.token, 16), context + Bytes{uint8_t(domain)} + b);
    }
    Bytes challenge(const Peer& p) {
        require(p.kind == Kind::Apple && p.token.size() == 48);
        peer = p;
        offer = Bytes{1} + sub(p.token, 0, 16) + randomBytes(32);
        return offer + tag(1, offer);
    }
    Bytes accept(const Bytes& answer) {
        require(answer.size() == 65 && answer[0] == 2 && !offer.empty() && tx.empty());
        auto t = offer + sub(answer, 0, 33);
        offer.clear();
        require(equal(sub(answer, 33), tag(2, t)));
        auto salt = hash(t), root = sub(peer.token, 16);
        rx = derive(root, salt, context + bytes("phone->host"));
        tx = derive(root, salt, context + bytes("host->phone"));
        return Bytes{3} + tag(3, t);
    }
    Frame open(const Bytes& message) {
        require(message.size() == 34 && message[0] == 4);
        auto number = sub(message, 1, 8);
        uint64_t seq = 0;
        for (auto c : number)
            seq = (seq << 8) | c;
        require(seq > received);
        auto plain = cipher(false, EVP_chacha20_poly1305(), rx, Bytes(4) + number, sub(message, 9),
                            context + sub(message, 0, 9));
        Frame f{};
        require(plain.size() == 9);
        std::copy(plain.begin(), plain.end(), f.begin());
        require(valid(f));
        received = seq;
        return f;
    }
    Bytes heartbeat() {
        require(received > 0 && sent < UINT64_MAX);
        auto number = counter(++sent), header = Bytes{4} + number;
        return header + cipher(true, EVP_chacha20_poly1305(), tx, Bytes(4) + number, Bytes{8} + Bytes(8),
                               context + header);
    }
    Bytes fragment(const Bytes& packet) {
        require(packet.size() > 1 && packet[0] <= 3 && bool(packet[0] & 1) == partial.empty() &&
                partial.size() + packet.size() - 1 <= 180);
        partial = partial + sub(packet, 1);
        if (!(packet[0] & 2))
            return {};
        Bytes result;
        result.swap(partial);
        return result;
    }
};
} // namespace pad
