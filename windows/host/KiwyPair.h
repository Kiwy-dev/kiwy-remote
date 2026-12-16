#pragma once
#include <string>

namespace tv {
// One explicit grant for the lifetime of the visible Windows sharing window.
struct KiwyPair {
    std::string self, peer;
    bool accepts(const std::string& selfID, const std::string& peerID) const {
        return !self.empty() && !peer.empty() && self != peer && self == selfID && peer == peerID;
    }
};
}
