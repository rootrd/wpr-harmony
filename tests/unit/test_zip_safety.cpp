// G3/F2: unit tests for zip_reader safety helpers (CRC check, cancel, cleanup).
#include "zip_reader.h"

#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

using namespace wpr;

static int gFailed = 0;

static void Check(bool cond, const std::string &name) {
  printf("%s %s\n", cond ? "PASS" : "FAIL", name.c_str());
  if (!cond) ++gFailed;
}

int main(int argc, char **argv) {
  if (argc < 3) {
    fprintf(stderr, "usage: %s <valid.xap> <scratch-dir>\n", argv[0]);
    return 2;
  }
  const std::string xap = argv[1];
  const std::string scratch = argv[2];

  // 1) OpenZip + ValidateEntries accepts the valid fixture.
  FILE *fp = fopen(xap.c_str(), "rb");
  Check(fp != nullptr, "open_valid_xap");
  std::vector<ZipEntry> entries;
  Check(fp && OpenZip(fp, entries), "openzip_valid");
  std::string reason;
  Check(ValidateEntries(entries, reason), "validate_entries_valid");

  // 2) ValidateEntries rejects crafted bad lists.
  {
    ZipEntry e;
    e.name = "../evil";
    e.method = 0;
    e.uncompressedSize = 4;
    e.compressedSize = 4;
    std::vector<ZipEntry> bad{e};
    Check(!ValidateEntries(bad, reason), "reject_traversal");
  }
  {
    std::vector<ZipEntry> bad;
    for (char c : std::string("A.dll")) {
      ZipEntry e;
      e.name = std::string("game") + c + ".dll";
      e.method = 0;
      e.uncompressedSize = 8;
      e.compressedSize = 8;
      bad.push_back(e);
    }
    ZipEntry dup;
    dup.name = "GAME1.DLL";
    dup.method = 0;
    dup.uncompressedSize = 8;
    dup.compressedSize = 8;
    bad.push_back(dup);
    Check(!ValidateEntries(bad, reason), "reject_case_collision");
  }
  {
    ZipEntry e;
    e.name = "bomb.bin";
    e.method = 8;
    e.uncompressedSize = 100u * 1024u * 1024u;
    e.compressedSize = 1024;
    std::vector<ZipEntry> bad{e};
    Check(!ValidateEntries(bad, reason), "reject_zip_bomb_ratio");
  }

  // 3) ReadEntry validates CRC (valid fixture) and rejects a mutated crc.
  bool readOk = false;
  for (const auto &e : entries) {
    if (e.name == "Game1.dll") {
      std::string out;
      readOk = ReadEntry(fp, e, out) && out.size() == e.uncompressedSize;
      ZipEntry badCrc = e;
      badCrc.crc32 ^= 0x12345678u;
      std::string out2;
      Check(!ReadEntry(fp, badCrc, out2), "reject_crc_mismatch_readentry");
      break;
    }
  }
  Check(readOk, "readentry_valid_crc");

  // 4) ExtractAll writes files and RemoveTree cleans them up.
  RemoveTree(scratch);
  int extracted = 0, skipped = 0;
  bool exOk = ExtractAll(fp, entries, scratch, extracted, skipped);
  Check(exOk && extracted == 5 && skipped == 0, "extract_all_valid");
  FILE *chk = fopen((scratch + "/Game1.dll").c_str(), "rb");
  Check(chk != nullptr, "extracted_file_exists");
  if (chk) fclose(chk);

  // 5) Cancel stops extraction early and reports failure.
  RemoveTree(scratch + "_cancel");
  int ex2 = 0, sk2 = 0;
  bool cancelOk = ExtractAll(fp, entries, scratch + "_cancel", ex2, sk2, nullptr,
                             []() { return true; });
  Check(!cancelOk, "extract_all_cancel_stops");
  RemoveTree(scratch + "_cancel");

  RemoveTree(scratch);
  FILE *gone = fopen((scratch + "/Game1.dll").c_str(), "rb");
  Check(gone == nullptr, "removetree_cleans");
  if (gone) fclose(gone);

  fclose(fp);
  printf("\n%s\n", gFailed == 0 ? "zip safety tests passed" : "zip safety tests FAILED");
  return gFailed == 0 ? 0 : 1;
}
