// lrzip 0.660's own program, which writes the lrzip files older lrzip versions
// read. The app builds the same file into the lrzip06 program it carries
// (LrzipCodec); tests run the one SwiftPM builds.
#include "CLrzip06.h"

int main(int argc, char *argv[]) {
    return lrzip_main(argc, argv);
}
