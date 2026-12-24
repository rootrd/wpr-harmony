#include "zip_reader.h"

#include <zlib.h>
#include <sys/stat.h>
#include <dirent.h>
#include <unistd.h>
#include <cerrno>
#include <cstring>
#include <fstream>
#include <set>

namespace wpr {

// F2 limits: generous for real WP7/8 XAPs (max store package ~2 GB) but stop
// zip bombs and pathological archives before any byte is written to disk.
static const size_t kMaxEntries = 20000;
static const uint64_t kMaxEntryBytes = 512ull * 1024ull * 1024ull;
static const uint64_t kMaxTotalBytes = 2ull * 1024ull * 1024ull * 1024ull;
static const uint64_t kMaxRatioCheckAbove = 1ull * 1024ull * 1024ull;
static const uint64_t kMaxCompressionRatio = 200;

static bool IsValidUtf8(const std::string &s) {
  size_t i = 0;
  while (i < s.size()) {
    unsigned char c = static_cast<unsigned char>(s[i]);
    size_t need = 0;
    if (c < 0x80) need = 0;
    else if ((c & 0xE0) == 0xC0) need = 1;
    else if ((c & 0xF0) == 0xE0) need = 2;
    else if ((c & 0xF8) == 0xF0) need = 3;
    else return false;
    if (i + need >= s.size() && need > 0) return false;
    for (size_t k = 1; k <= need; ++k) {
      unsigned char cc = static_cast<unsigned char>(s[i + k]);
      if ((cc & 0xC0) != 0x80) return false;
    }
    i += need + 1;
  }
  return true;
}

static bool NameHasUnsafeChars(const std::string &s) {
  for (unsigned char c : s) {
    if (c < 0x20 || c == 0x7f) return true;
  }
  return false;
}

static uint16_t Rd16(const uint8_t *p) {
  return static_cast<uint16_t>(p[0]) | (static_cast<uint16_t>(p[1]) << 8);
}
static uint32_t Rd32(const uint8_t *p) {
  return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) |
         (static_cast<uint32_t>(p[2]) << 16) | (static_cast<uint32_t>(p[3]) << 24);
}

bool OpenZip(FILE *fp, std::vector<ZipEntry> &entries) {
  entries.clear();
  if (!fp) return false;
  if (fseek(fp, 0, SEEK_END) != 0) return false;
  long fileSize = ftell(fp);
  if (fileSize < 22) return false;

  // Locate End Of Central Directory record (0x06054b50).
  size_t tailSize = static_cast<size_t>(fileSize) < 65557 ? static_cast<size_t>(fileSize) : 65557;
  std::vector<uint8_t> tail(tailSize);
  if (fseek(fp, fileSize - static_cast<long>(tailSize), SEEK_SET) != 0) return false;
  if (fread(tail.data(), 1, tailSize, fp) != tailSize) return false;

  long eocdOffset = -1;
  for (long i = static_cast<long>(tailSize) - 22; i >= 0; --i) {
    if (Rd32(tail.data() + i) == 0x06054b50) {
      // Comment length must match remaining bytes.
      uint16_t commentLen = Rd16(tail.data() + i + 20);
      if (i + 22 + commentLen <= static_cast<long>(tailSize)) {
        eocdOffset = i;
        break;
      }
    }
  }
  if (eocdOffset < 0) return false;

  uint16_t diskNum = Rd16(tail.data() + eocdOffset + 4);
  uint16_t cdDisk = Rd16(tail.data() + eocdOffset + 6);
  uint16_t entriesOnDisk = Rd16(tail.data() + eocdOffset + 8);
  uint16_t totalEntries = Rd16(tail.data() + eocdOffset + 10);
  uint32_t cdSize = Rd32(tail.data() + eocdOffset + 12);
  uint32_t cdOffset = Rd32(tail.data() + eocdOffset + 16);
  if (diskNum != 0 || cdDisk != 0) return false;
  if (totalEntries != entriesOnDisk) return false;
  if (static_cast<uint64_t>(cdOffset) + cdSize > static_cast<uint64_t>(fileSize)) return false;

  std::vector<uint8_t> cd(cdSize);
  if (fseek(fp, static_cast<long>(cdOffset), SEEK_SET) != 0) return false;
  if (cdSize > 0 && fread(cd.data(), 1, cdSize, fp) != cdSize) return false;

  size_t pos = 0;
  for (uint16_t i = 0; i < totalEntries; ++i) {
    if (pos + 46 > cd.size() || Rd32(cd.data() + pos) != 0x02014b50) return false;
    ZipEntry e;
    e.flags = Rd16(cd.data() + pos + 8);
    e.method = Rd16(cd.data() + pos + 10);
    e.crc32 = Rd32(cd.data() + pos + 16);
    e.compressedSize = Rd32(cd.data() + pos + 20);
    e.uncompressedSize = Rd32(cd.data() + pos + 24);
    uint16_t nameLen = Rd16(cd.data() + pos + 28);
    uint16_t extraLen = Rd16(cd.data() + pos + 30);
    uint16_t commentLen = Rd16(cd.data() + pos + 32);
    e.localHeaderOffset = Rd32(cd.data() + pos + 42);
    if (pos + 46 + nameLen + extraLen + commentLen > cd.size()) return false;
    e.name.assign(reinterpret_cast<const char *>(cd.data() + pos + 46), nameLen);
    entries.push_back(std::move(e));
    pos += 46 + nameLen + extraLen + commentLen;
  }
  return true;
}

bool ReadEntry(FILE *fp, const ZipEntry &entry, std::string &out) {
  out.clear();
  if (!fp || entry.isDir()) return true;
  if (entry.method != 0 && entry.method != 8) return false;

  uint8_t hdr[30];
  if (fseek(fp, static_cast<long>(entry.localHeaderOffset), SEEK_SET) != 0) return false;
  if (fread(hdr, 1, 30, fp) != 30) return false;
  if (Rd32(hdr) != 0x04034b50) return false;
  uint16_t nameLen = Rd16(hdr + 26);
  uint16_t extraLen = Rd16(hdr + 28);
  long dataOffset = static_cast<long>(entry.localHeaderOffset) + 30 + nameLen + extraLen;
  if (fseek(fp, dataOffset, SEEK_SET) != 0) return false;

  if (entry.method == 0) {
    out.resize(entry.uncompressedSize);
    if (entry.uncompressedSize > 0 &&
        fread(&out[0], 1, entry.uncompressedSize, fp) != entry.uncompressedSize) {
      return false;
    }
    uLong crc = crc32(0L, Z_NULL, 0);
    crc = crc32(crc, reinterpret_cast<const Bytef *>(out.data()), static_cast<uInt>(out.size()));
    return static_cast<uint32_t>(crc) == entry.crc32;
  }

  std::vector<uint8_t> comp(entry.compressedSize);
  if (entry.compressedSize > 0 &&
      fread(comp.data(), 1, entry.compressedSize, fp) != entry.compressedSize) {
    return false;
  }

  z_stream zs{};
  if (inflateInit2(&zs, -MAX_WBITS) != Z_OK) return false;
  const size_t kChunk = 1 << 16;
  std::vector<uint8_t> buf(kChunk);
  zs.next_in = comp.data();
  zs.avail_in = static_cast<uInt>(comp.size());
  bool ok = true;
  for (;;) {
    zs.next_out = buf.data();
    zs.avail_out = static_cast<uInt>(kChunk);
    int ret = inflate(&zs, Z_NO_FLUSH);
    size_t produced = kChunk - zs.avail_out;
    if (produced > 0) out.append(reinterpret_cast<const char *>(buf.data()), produced);
    if (ret == Z_STREAM_END) break;
    if (ret != Z_OK) { ok = false; break; }
    if (out.size() > 256u * 1024u * 1024u) { ok = false; break; }
  }
  inflateEnd(&zs);
  if (ok) {
    uLong crc = crc32(0L, Z_NULL, 0);
    crc = crc32(crc, reinterpret_cast<const Bytef *>(out.data()), static_cast<uInt>(out.size()));
    if (static_cast<uint32_t>(crc) != entry.crc32) ok = false;
  }
  return ok;
}

static bool Mkdirs(const std::string &path) {
  if (path.empty()) return true;
  std::string cur;
  size_t i = 0;
  if (path[0] == '/') { cur = "/"; i = 1; }
  for (; i < path.size(); ++i) {
    if (path[i] == '/') {
      if (!cur.empty() && cur.back() != '/') {
        if (mkdir(cur.c_str(), 0755) != 0 && errno != EEXIST) return false;
      }
      cur.push_back('/');
    } else {
      cur.push_back(path[i]);
    }
  }
  if (!cur.empty() && cur.back() != '/') {
    if (mkdir(cur.c_str(), 0755) != 0 && errno != EEXIST) return false;
  }
  return true;
}

static bool SafeRelativeName(const std::string &name, std::string &safe) {
  if (name.empty()) return false;
  if (name[0] == '/' || name[0] == '\\') return false;
  if (name.size() > 2 && name[1] == ':') return false;
  std::string norm;
  for (char c : name) norm.push_back(c == '\\' ? '/' : c);
  size_t start = 0;
  while (start < norm.size() && norm[start] == '/') ++start;
  norm = norm.substr(start);
  if (norm.empty() || norm.find("..") != std::string::npos) return false;
  safe = norm;
  return true;
}

bool ValidateEntries(const std::vector<ZipEntry> &entries, std::string &reason) {
  if (entries.size() > kMaxEntries) {
    reason = "too many entries: " + std::to_string(entries.size()) + " (limit " + std::to_string(kMaxEntries) + ")";
    return false;
  }
  uint64_t total = 0;
  std::set<std::string> seen;
  for (const auto &e : entries) {
    if (e.name.empty()) {
      reason = "empty entry name";
      return false;
    }
    if (!IsValidUtf8(e.name) || NameHasUnsafeChars(e.name)) {
      reason = "invalid entry name (bad UTF-8 or control characters)";
      return false;
    }
    std::string safe;
    if (!SafeRelativeName(e.name, safe)) {
      reason = "unsafe entry path: " + e.name;
      return false;
    }
    if (e.method != 0 && e.method != 8) {
      reason = "unsupported compression method " + std::to_string(e.method) + ": " + e.name;
      return false;
    }
    if (e.uncompressedSize > kMaxEntryBytes) {
      reason = "entry too large: " + e.name;
      return false;
    }
    total += e.uncompressedSize;
    if (total > kMaxTotalBytes) {
      reason = "total uncompressed size exceeds limit";
      return false;
    }
    if (!e.isDir() && e.uncompressedSize > kMaxRatioCheckAbove) {
      if (e.compressedSize == 0) {
        reason = "suspicious compression ratio (zero compressed size): " + e.name;
        return false;
      }
      if (static_cast<uint64_t>(e.uncompressedSize) >
          static_cast<uint64_t>(e.compressedSize) * kMaxCompressionRatio) {
        reason = "zip bomb suspected (compression ratio > 200:1): " + e.name;
        return false;
      }
    }
    // Duplicate or case-colliding names would let a later entry silently overwrite
    // an earlier one (e.g. a patched DLL replacing the entry assembly).
    std::string key = safe;
    for (char &c : key) {
      if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
      if (c == '\\') c = '/';
    }
    if (e.isDir()) {
      if (!key.empty() && key.back() != '/') key.push_back('/');
    } else {
      if (!seen.insert(key).second) {
        reason = "duplicate entry name: " + e.name;
        return false;
      }
    }
  }
  return true;
}

uint64_t TotalUncompressedBytes(const std::vector<ZipEntry> &entries) {
  uint64_t total = 0;
  for (const auto &e : entries) total += e.uncompressedSize;
  return total;
}

void RemoveTree(const std::string &dir) {
  if (dir.empty()) return;
  struct stat st;
  if (lstat(dir.c_str(), &st) != 0) return;
  if (!S_ISDIR(st.st_mode)) {
    remove(dir.c_str());
    return;
  }
  DIR *d = opendir(dir.c_str());
  if (d) {
    struct dirent *ent;
    while ((ent = readdir(d)) != nullptr) {
      if (strcmp(ent->d_name, ".") == 0 || strcmp(ent->d_name, "..") == 0) continue;
      RemoveTree(dir + "/" + ent->d_name);
    }
    closedir(d);
  }
  rmdir(dir.c_str());
}

struct ZipLocalData {
  uint32_t headerOffset = 0; // file offset of local file header
  long dataOffset = 0;       // file offset of entry payload
};

static bool ResolveLocalData(FILE *fp, const ZipEntry &entry, ZipLocalData &loc) {
  if (!fp || entry.isDir()) return false;
  if (entry.method != 0 && entry.method != 8) return false;
  uint8_t hdr[30];
  if (fseek(fp, static_cast<long>(entry.localHeaderOffset), SEEK_SET) != 0) return false;
  if (fread(hdr, 1, 30, fp) != 30) return false;
  if (Rd32(hdr) != 0x04034b50) return false;
  uint16_t nameLen = Rd16(hdr + 26);
  uint16_t extraLen = Rd16(hdr + 28);
  loc.headerOffset = 0;
  loc.dataOffset = static_cast<long>(entry.localHeaderOffset) + 30 + nameLen + extraLen;
  return fseek(fp, loc.dataOffset, SEEK_SET) == 0;
}

// Streams one entry from the archive directly into destPath using 64 KB buffers.
// Keeps peak memory at O(64 KB) instead of the full uncompressed entry size.
static bool ExtractEntryToFile(FILE *fp, const ZipEntry &entry, const std::string &destPath,
                               const std::function<bool()> &isCancelled) {
  ZipLocalData loc;
  if (!ResolveLocalData(fp, entry, loc)) return false;

  FILE *out = fopen(destPath.c_str(), "wb");
  if (!out) return false;

  const size_t kChunk = 1 << 16;
  bool ok = true;
  uLong crc = crc32(0L, Z_NULL, 0);
  if (entry.method == 0) {
    if (entry.uncompressedSize > kMaxEntryBytes) {
      fclose(out);
      remove(destPath.c_str());
      return false;
    }
    std::vector<uint8_t> buf(kChunk);
    uint64_t remaining = entry.uncompressedSize;
    while (remaining > 0) {
      if (isCancelled && isCancelled()) { ok = false; break; }
      size_t want = remaining < buf.size() ? static_cast<size_t>(remaining) : buf.size();
      if (fread(buf.data(), 1, want, fp) != want ||
          fwrite(buf.data(), 1, want, out) != want) {
        ok = false;
        break;
      }
      crc = crc32(crc, buf.data(), static_cast<uInt>(want));
      remaining -= want;
    }
  } else {
    z_stream zs{};
    if (inflateInit2(&zs, -MAX_WBITS) != Z_OK) {
      fclose(out);
      remove(destPath.c_str());
      return false;
    }
    std::vector<uint8_t> inBuf(kChunk);
    std::vector<uint8_t> outBuf(kChunk);
    uint64_t compRemaining = entry.compressedSize;
    uint64_t totalOut = 0;
    bool streamEnd = false;
    zs.next_in = Z_NULL;
    zs.avail_in = 0;
    for (;;) {
      if (isCancelled && isCancelled()) {
        ok = false;
        break;
      }
      if (zs.avail_in == 0 && compRemaining > 0) {
        size_t want = compRemaining < inBuf.size() ? static_cast<size_t>(compRemaining) : inBuf.size();
        if (fread(inBuf.data(), 1, want, fp) != want) {
          ok = false;
          break;
        }
        compRemaining -= want;
        zs.next_in = inBuf.data();
        zs.avail_in = static_cast<uInt>(want);
      }
      zs.next_out = outBuf.data();
      zs.avail_out = static_cast<uInt>(outBuf.size());
      int ret = inflate(&zs, Z_NO_FLUSH);
      size_t produced = outBuf.size() - zs.avail_out;
      if (produced > 0) {
        if (fwrite(outBuf.data(), 1, produced, out) != produced) {
          ok = false;
          break;
        }
        crc = crc32(crc, outBuf.data(), static_cast<uInt>(produced));
        totalOut += produced;
        // Guard against zip bombs: 512 MiB per entry, and stop if the stream
        // produces far more than the central directory declared.
        if (totalOut > kMaxEntryBytes ||
            (entry.uncompressedSize > 0 && totalOut > static_cast<uint64_t>(entry.uncompressedSize) + 65536ull)) {
          ok = false;
          break;
        }
      }
      if (ret == Z_STREAM_END) {
        streamEnd = true;
        break;
      }
      if (ret != Z_OK) {
        ok = false;
        break;
      }
      if (zs.avail_in == 0 && compRemaining == 0 && produced == 0) {
        // Input exhausted without Z_STREAM_END -> truncated deflate stream.
        ok = false;
        break;
      }
    }
    inflateEnd(&zs);
    if (!streamEnd) ok = false;
  }

  if (ok && static_cast<uint32_t>(crc) != entry.crc32) ok = false;
  if (fclose(out) != 0) ok = false;
  if (!ok) remove(destPath.c_str());
  return ok;
}

bool ExtractAll(FILE *fp, const std::vector<ZipEntry> &entries,
                const std::string &destDir, int &extractedCount, int &skippedCount,
                const std::function<void(int, int)> &progress,
                const std::function<bool()> &isCancelled) {
  extractedCount = 0;
  skippedCount = 0;
  if (!fp) return false;
  if (!Mkdirs(destDir)) return false;

  int total = static_cast<int>(entries.size());
  int processed = 0;
  for (const auto &entry : entries) {
    if (isCancelled && isCancelled()) return false;
    std::string rel;
    if (!SafeRelativeName(entry.name, rel)) {
      ++skippedCount;
      if (progress) progress(++processed, total);
      continue;
    }
    std::string full = destDir;
    if (!full.empty() && full.back() != '/') full.push_back('/');
    full += rel;

    if (entry.isDir()) {
      if (!Mkdirs(full)) ++skippedCount;
      if (progress) progress(++processed, total);
      continue;
    }
    size_t slash = full.rfind('/');
    if (slash != std::string::npos) {
      if (!Mkdirs(full.substr(0, slash))) {
        ++skippedCount;
        if (progress) progress(++processed, total);
        continue;
      }
    }
    if (!ExtractEntryToFile(fp, entry, full, isCancelled)) ++skippedCount;
    else ++extractedCount;
    if (progress) progress(++processed, total);
  }
  return true;
}

bool ReadAllBytes(const std::string &path, std::string &out) {
  std::ifstream ifs(path, std::ios::binary);
  if (!ifs) return false;
  out.assign((std::istreambuf_iterator<char>(ifs)), std::istreambuf_iterator<char>());
  return true;
}

} // namespace wpr
