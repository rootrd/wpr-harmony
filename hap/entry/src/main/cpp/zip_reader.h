#ifndef WPR_ZIP_READER_H
#define WPR_ZIP_READER_H

#include <cstdint>
#include <cstdio>
#include <functional>
#include <string>
#include <vector>

namespace wpr {

struct ZipEntry {
  std::string name;
  uint16_t flags = 0;
  uint32_t method = 0;
  uint32_t compressedSize = 0;
  uint32_t uncompressedSize = 0;
  uint32_t crc32 = 0;
  uint32_t localHeaderOffset = 0;
  bool isDir() const { return !name.empty() && name.back() == '/'; }
};

// Reads ZIP central directory (ZIP32 / EOCD). Returns false on invalid archive.
bool OpenZip(FILE *fp, std::vector<ZipEntry> &entries);

// Reads one entry, inflating deflate (method 8) or copying stored (method 0).
bool ReadEntry(FILE *fp, const ZipEntry &entry, std::string &out);

// Streaming extraction: inflates/copies directly into a file in 64 KB chunks
// (no whole-entry buffering) so large XAP payloads stay memory-bounded.
// progress(processedEntries, totalEntries) is invoked after every entry.
bool ExtractAll(FILE *fp, const std::vector<ZipEntry> &entries,
                const std::string &destDir, int &extractedCount, int &skippedCount,
                const std::function<void(int, int)> &progress = nullptr);

// Reads a whole file into a string.
bool ReadAllBytes(const std::string &path, std::string &out);

} // namespace wpr

#endif
