// Host unit-test driver: compiles wpr_core.cpp against shim headers and runs the
// real ValidateXapFile against generated XAP fixtures (see run.sh / compare.py).
#include "../../hap/entry/src/main/cpp/wpr_core.cpp"

#include <cstdio>

int main(int argc, char **argv) {
  int failures = 0;
  for (int i = 1; i < argc; ++i) {
    wpr::XapInfo info;
    std::string code, msg;
    bool ok = wpr::ValidateXapFile(argv[i], info, code, msg);
    if (ok) {
      printf("%s\tOK\t%s\t%d\n", argv[i], info.manifest.title.c_str(),
             static_cast<int>(info.entries.size()));
    } else {
      printf("%s\t%s\t%s\n", argv[i], code.c_str(), msg.c_str());
      ++failures;
    }
  }
  return failures == 0 ? 0 : 2; // exit 2 just means "some fixtures were rejected"
}
