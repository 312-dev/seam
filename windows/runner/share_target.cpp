#include "share_target.h"

#include <windows.h>

#include <appmodel.h>
#include <winrt/Windows.ApplicationModel.Activation.h>
#include <winrt/Windows.ApplicationModel.DataTransfer.ShareTarget.h>
#include <winrt/Windows.ApplicationModel.DataTransfer.h>
#include <winrt/Windows.ApplicationModel.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Storage.Streams.h>
#include <winrt/Windows.Storage.h>

#include <chrono>
#include <filesystem>
#include <thread>

namespace {

namespace activation = winrt::Windows::ApplicationModel::Activation;
using winrt::Windows::ApplicationModel::AppInstance;
using winrt::Windows::ApplicationModel::DataTransfer::DataPackageView;
using winrt::Windows::ApplicationModel::DataTransfer::StandardDataFormats;
using winrt::Windows::Graphics::Imaging::BitmapAlphaMode;
using winrt::Windows::Graphics::Imaging::BitmapDecoder;
using winrt::Windows::Graphics::Imaging::BitmapEncoder;
using winrt::Windows::Graphics::Imaging::BitmapPixelFormat;
using winrt::Windows::Storage::ApplicationData;
using winrt::Windows::Storage::CreationCollisionOption;
using winrt::Windows::Storage::FileAccessMode;
using winrt::Windows::Storage::NameCollisionOption;
using winrt::Windows::Storage::StorageFile;
using winrt::Windows::Storage::StorageFolder;

constexpr char kText[] = "--shared-text=";
constexpr char kLink[] = "--shared-link=";
constexpr char kFile[] = "--shared-file=";
constexpr char kUnreadable[] = "--shared-unreadable";

// The copies of a share are removed with the next share that needs copies
// once they are this old: by then the app has sent them or dropped them.
constexpr auto kCopiesKept = std::chrono::hours(24);

bool IsPackaged() {
  UINT32 length = 0;
  return ::GetCurrentPackageFullName(&length, nullptr) !=
         APPMODEL_ERROR_NO_PACKAGE;
}

// The share's own folder for copies, TempState\shared\share*, made when the
// first copy is.
class Copies {
 public:
  StorageFolder Folder() {
    if (!folder_) {
      StorageFolder all = ApplicationData::Current()
                              .TemporaryFolder()
                              .CreateFolderAsync(
                                  L"shared", CreationCollisionOption::OpenIfExists)
                              .get();
      RemoveOld(std::filesystem::path(std::wstring(all.Path())));
      folder_ = all.CreateFolderAsync(L"share",
                                      CreationCollisionOption::GenerateUniqueName)
                    .get();
    }
    return folder_;
  }

 private:
  static void RemoveOld(const std::filesystem::path& all) {
    const auto now = std::filesystem::file_time_type::clock::now();
    std::error_code error;
    for (const auto& entry : std::filesystem::directory_iterator(all, error)) {
      std::error_code entry_error;
      const auto written = entry.last_write_time(entry_error);
      if (!entry_error && now - written > kCopiesKept) {
        std::filesystem::remove_all(entry.path(), entry_error);
      }
    }
  }

  StorageFolder folder_{nullptr};
};

std::string Utf8(const winrt::hstring& text) {
  std::string utf8 = winrt::to_string(text);
  // Arguments end at a zero byte on their way to a running instance
  // (activation.h).
  std::erase(utf8, '\0');
  return utf8;
}

// The path of |file|, or of a copy when this process cannot read it there.
winrt::hstring PathOf(const StorageFile& file, Copies& copies) {
  winrt::hstring path = file.Path();
  if (!path.empty() &&
      ::GetFileAttributesW(path.c_str()) != INVALID_FILE_ATTRIBUTES) {
    return path;
  }
  return file
      .CopyAsync(copies.Folder(), file.Name(),
                 NameCollisionOption::GenerateUniqueName)
      .get()
      .Path();
}

// Writes the shared bitmap as a PNG among the copies, and gives its path.
winrt::hstring SaveBitmap(const DataPackageView& data, Copies& copies) {
  auto source = data.GetBitmapAsync().get().OpenReadAsync().get();
  BitmapDecoder decoder = BitmapDecoder::CreateAsync(source).get();
  auto pixels = decoder
                    .GetSoftwareBitmapAsync(BitmapPixelFormat::Bgra8,
                                            BitmapAlphaMode::Straight)
                    .get();
  StorageFile file =
      copies.Folder()
          .CreateFileAsync(L"image.png",
                           CreationCollisionOption::GenerateUniqueName)
          .get();
  auto stream = file.OpenAsync(FileAccessMode::ReadWrite).get();
  BitmapEncoder encoder =
      BitmapEncoder::CreateAsync(BitmapEncoder::PngEncoderId(), stream).get();
  encoder.SetSoftwareBitmap(pixels);
  encoder.FlushAsync().get();
  stream.Close();
  return file.Path();
}

// Reads what was shared in the order SharedArguments names: the text, the
// link, then the files, or the bitmap when no file came with it.
std::vector<std::string> ReadShare(
    const activation::ShareTargetActivatedEventArgs& args) {
  auto share = args.ShareOperation();
  share.ReportStarted();
  std::vector<std::string> arguments;
  try {
    DataPackageView data = share.Data();
    Copies copies;
    std::string text;
    std::string link;
    if (data.Contains(StandardDataFormats::Text())) {
      try {
        text = Utf8(data.GetTextAsync().get());
      } catch (const winrt::hresult_error&) {
        arguments.push_back(kUnreadable);
      }
    }
    if (data.Contains(StandardDataFormats::WebLink())) {
      try {
        link = Utf8(data.GetWebLinkAsync().get().AbsoluteUri());
      } catch (const winrt::hresult_error&) {
        arguments.push_back(kUnreadable);
      }
    }
    // Some apps offer a link as text too.
    if (!text.empty() && text != link) {
      arguments.push_back(kText + text);
    }
    if (!link.empty()) {
      arguments.push_back(kLink + link);
    }
    bool files = false;
    if (data.Contains(StandardDataFormats::StorageItems())) {
      for (const auto& item : data.GetStorageItemsAsync().get()) {
        // A folder has nothing to send.
        StorageFile file = item.try_as<StorageFile>();
        if (!file) {
          continue;
        }
        files = true;
        try {
          arguments.push_back(kFile + Utf8(PathOf(file, copies)));
        } catch (const winrt::hresult_error&) {
          arguments.push_back(kUnreadable);
        }
      }
    }
    if (!files && data.Contains(StandardDataFormats::Bitmap())) {
      try {
        arguments.push_back(kFile + Utf8(SaveBitmap(data, copies)));
      } catch (const winrt::hresult_error&) {
        arguments.push_back(kUnreadable);
      }
    }
    share.ReportCompleted();
  } catch (const winrt::hresult_error& e) {
    arguments.push_back(kUnreadable);
    share.ReportError(e.message());
  }
  return arguments;
}

}  // namespace

std::vector<std::string> TakeSharedContent() {
  if (!IsPackaged()) {
    return {};
  }
  std::vector<std::string> arguments;
  // The share is read with WinRT's blocking get(), which a single-threaded
  // apartment such as the main thread's must not call, so on a thread of its
  // own.
  std::thread reader([&arguments] {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    try {
      auto args = AppInstance::GetActivatedEventArgs();
      if (args && args.Kind() == activation::ActivationKind::ShareTarget) {
        arguments =
            ReadShare(args.as<activation::ShareTargetActivatedEventArgs>());
      }
    } catch (const winrt::hresult_error& e) {
      ::OutputDebugStringW(
          (L"Seam: reading the activation failed: " + e.message() + L"\n")
              .c_str());
    }
    winrt::uninit_apartment();
  });
  reader.join();
  return arguments;
}
