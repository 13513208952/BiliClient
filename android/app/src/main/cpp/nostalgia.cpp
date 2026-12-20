#include <usearch/index_dense.hpp>
#include <cstdio>
#include <memory>
#include <mutex>
#include <string>

using namespace unum::usearch;
namespace {
// FeedStore runs in short-lived isolates. Keep the graphs process-local, not
// tied to the lifetime of a Dart isolate. Database writes serialize sessions.
struct Graphs {
    std::string directory;
    int64_t revision = 0;
    index_dense_t videos, interests;

    static index_dense_t make() {
        auto result = index_dense_t::make(metric_punned_t(128, metric_kind_t::cos_k, scalar_kind_t::i8_k));
        result.error.raise();
        result.index.reserve({256, 1});
        return std::move(result.index);
    }
    explicit Graphs(const char* path) : directory(path), videos(make()), interests(make()) {}
    std::string file(int slot, bool user) const {
        return directory + (user ? "/interest-v1-" : "/video-v1-") + std::to_string(slot) + ".usearch";
    }
    void restore(int slot, int64_t saved) {
        for (bool user : {false, true}) {
            auto& graph = user ? interests : videos;
            graph.load(file(slot, user).c_str()).error.raise();
            if (graph.dimensions() != 128) throw std::runtime_error("wrong index dimensions");
            // USearch 2.17 load() resets the thread pool before allocating its
            // conversion buffer. Recreate the float -> int8 scratch space.
            graph.reserve({std::max<size_t>(256, graph.capacity()), 1});
        }
        revision = saved;
    }
    void checkpoint(int slot) {
        // Write the inactive pair. SQLite only publishes its slot after both
        // saves succeed. All revisions remain replayable from feed metadata.
        videos.save(file(slot, false).c_str()).error.raise();
        interests.save(file(slot, true).c_str()).error.raise();
    }
    static void put(index_dense_t& graph, uint64_t aid, const float* vector) {
        if (graph.contains(aid)) graph.remove(aid).error.raise();
        if (!vector) return;
        if (graph.size() == graph.capacity()) graph.reserve({graph.capacity() * 2 + 256, 1});
        graph.add(aid, vector).error.raise();
    }
};
std::unique_ptr<Graphs> cache;
std::mutex gate;
}

#define API extern "C" __attribute__((visibility("default")))
API int64_t ann_open(const char* path, int64_t committed, int64_t saved, int slot) noexcept {
    std::lock_guard<std::mutex> lock(gate);
    try {
        if (!cache || cache->directory != path || cache->revision != committed) {
            cache.reset();
            cache = std::make_unique<Graphs>(path);
            if (saved) {
                try { cache->restore(slot, saved); }
                catch (const std::exception&) {
                    cache.reset();
                    cache = std::make_unique<Graphs>(path);
                }
            }
        }
        return cache->revision;
    } catch (const std::exception&) { cache.reset(); return -1; }
}
API void ann_release() noexcept {
    std::lock_guard<std::mutex> lock(gate);
    cache.reset();
}
API int ann_put(int64_t revision, int64_t aid, const float* vector, int positive) noexcept {
    std::lock_guard<std::mutex> lock(gate);
    if (!cache) return -1;
    try {
        Graphs::put(cache->videos, aid, vector);
        Graphs::put(cache->interests, aid, positive ? vector : nullptr);
        cache->revision = revision;
        return 0;
    } catch (const std::exception&) { cache.reset(); return -1; }
}
API int ann_search(int user, const float* query, int limit, int64_t* keys, float* distances) noexcept {
    std::lock_guard<std::mutex> lock(gate);
    if (!cache) return -1;
    try {
        auto& graph = user ? cache->interests : cache->videos;
        if (graph.size() == 0) return 0;
        auto hits = graph.search(query, std::min(graph.size(), size_t(limit)));
        hits.error.raise();
        for (size_t i = 0; i < hits.size(); ++i) {
            keys[i] = hits[i].member.key;
            distances[i] = hits[i].distance;
        }
        return int(hits.size());
    } catch (const std::exception&) { return -1; }
}
API int ann_save(int slot) noexcept {
    std::lock_guard<std::mutex> lock(gate);
    if (!cache) return -1;
    try { cache->checkpoint(slot); return 0; }
    catch (const std::exception&) { return -1; }
}
