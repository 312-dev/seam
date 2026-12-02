#ifndef RUNNER_SHARE_TARGET_H_
#define RUNNER_SHARE_TARGET_H_

#include <string>
#include <vector>

// What the Windows share sheet hands Seam when it is picked there, as
// arguments for Dart (SharedArguments in lib/utils/windows_activation.dart):
// "--shared-text=" and "--shared-link=" followed by the shared text and link,
// "--shared-file=" followed by a file's full path, one per file, and
// "--shared-unreadable" for an item that could not be read.
//
// Only the packaged build is a share target (the manifest's
// windows.shareTarget, added by scripts/msix_share_target.dart); for any
// other launch, and always for the direct download build, which has no
// package identity, this is empty.
//
// A file comes with the path it has. One without a path this process can
// read, and a picture shared as a bitmap, is copied into the package's
// TempState folder first. The share is reported complete before this
// returns, so the app that shared is done with it.
std::vector<std::string> TakeSharedContent();

#endif  // RUNNER_SHARE_TARGET_H_
