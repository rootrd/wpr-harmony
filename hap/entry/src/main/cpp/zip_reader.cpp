#include "zip_reader.h"

#include <zlib.h>
#include <sys/stat.h>
#include <cerrno>
#include <cstring>
#include <fstream>

namespace wpr {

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
    return true;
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
static bool ExtractEntryToFile(FILE *fp, const ZipEntry &entry, const std::string &destPath) {
  ZipLocalData loc;
  if (!ResolveLocalData(fp, entry, loc)) return false;

  FILE *out = fopen(destPath.c_str(), "wb");
  if (!out) return false;

  const size_t kChunk = 1 << 16;
  bool ok = true;
  if (entry.method == 0) {
    std::vector<uint8_t> buf(kChunk);
    uint64_t remaining = entry.uncompressedSize;
    while (remaining > 0) {
      size_t want = remaining < buf.size() ? static_cast<size_t>(remaining) : buf.size();
      if (fread(buf.data(), 1, want, fp) != want ||
          fwrite(buf.data(), 1, want, out) != want) {
        ok = false;
        break;
      }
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
        totalOut += produced;
        // Guard against zip bombs (1 GiB per entry).
        if (totalOut > 1024ull * 1024ull * 1024ull) {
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

  if (fclose(out) != 0) ok = false;
  if (!ok) remove(destPath.c_str());
  return ok;
}

bool ExtractAll(FILE *fp, const std::vector<ZipEntry> &entries,
                const std::string &destDir, int &extractedCount, int &skippedCount,
                const std::function<void(int, int)> &progress) {
  extractedCount = 0;
  skippedCount = 0;
  if (!fp) return false;
  if (!Mkdirs(destDir)) return false;

  int total = static_cast<int>(entries.size());
  int processed = 0;
  for (const auto &entry : entries) {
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
    if (!ExtractEntryToFile(fp, entry, full)) ++skippedCount;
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
