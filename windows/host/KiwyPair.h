#pragma once
#include <charconv>
#include <ctime>
#include <cstdint>
#include <string>
#include <vector>

namespace tv {
struct KiwyGrant {
    std::string peer, generation;
    int64_t until = 0;
    bool filesOnly() const { return generation=="files"; }
    bool persistent() const { return generation != "-" && !filesOnly(); }
};

// The parent passes only the grants explicitly selected for this sharing run.
struct KiwyPair {
    std::string self, windowsCertificate;
    std::vector<KiwyGrant> grants;
    static bool valid(const std::string& id) {
        return !id.empty() && id.size() <= 96 &&
            id.find_first_not_of("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")==std::string::npos;
    }
    // Use only the authenticated stable peer ID, never a client-provided path.
    // Escape uppercase so IDs differing only by case stay distinct on NTFS.
    static std::string inboxName(const std::string& peer) {
        if (!valid(peer)) return {};
        std::string name = "Equipo-";
        for (char c : peer) {
            if (c >= 'A' && c <= 'Z') name += '~';
            name += c;
        }
        return name;
    }
    bool add(std::string line, int64_t now) {
        auto a=line.find(' ');
        auto b=line.rfind(' ');
        if (a==b || grants.size()>=16 || !valid(self)) return false;
        KiwyGrant g{line.substr(0,a),line.substr(a+1,b-a-1)};
        const char* end=line.data()+line.size();
        auto parsed=std::from_chars(line.data()+b+1,end,g.until);
        if(parsed.ec!=std::errc{} || parsed.ptr!=end || !valid(g.peer) || g.peer==self ||
           !valid(g.generation) || (g.persistent() && (g.generation.size()!=32 || g.generation.find_first_not_of("0123456789abcdefABCDEF")!=std::string::npos)) ||
           g.until<=now || g.until>now+30*86400) return false;
        for(const auto& old:grants)
            if(old.peer==g.peer || (g.persistent() && old.generation==g.generation)) return false;
        grants.push_back(g);
        return true;
    }
    const KiwyGrant* lookup(const std::string& selfID, const std::string& peerID,
                           int64_t now=std::time(nullptr)) const {
        if(selfID==self) for(const auto& g:grants) if(g.peer==peerID && now<g.until) return &g;
        return nullptr;
    }
    // A permission expiring must not disconnect a second authorized device.
    // Per-request and per-session decisions still use lookup() for the actual peer.
    template<class Peers>
    bool canShare(const std::string& selfID, const Peers& peers, int64_t now) const {
        if (selfID != self) return false;
        for (const auto& peer : peers)
            if (lookup(selfID, peer.id, now)) return true;
        return false;
    }
    bool accepts(const std::string& selfID,const std::string& peerID) const {
        return lookup(selfID,peerID)!=nullptr;
    }
};
}
