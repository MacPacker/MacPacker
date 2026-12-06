// lrzip's own program. The app builds the same file into the lrzip program it
// carries (LrzipCodec); tests run the one SwiftPM builds.
#include "CLrzip.h"

int main(int argc, char *argv[]) {
    return lrzip_main(argc, argv);
}
