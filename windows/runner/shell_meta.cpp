// Fallback tag and cover reading through Windows itself (the same handlers
// Explorer uses). Lumora calls these through FFI, from its scan isolate, only for
// songs its own tag reader could not handle (WMA, raw AAC, WavPack, ...).
#include <windows.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <propkey.h>
#include <propvarutil.h>
#include <wincodec.h>

#include <string>

namespace {

template <class T> void SafeRelease(T** p) {
  if (*p) { (*p)->Release(); *p = nullptr; }
}

// Balanced COM setup for whatever thread the Dart isolate runs on.
struct Com {
  bool owned;
  Com() : owned(SUCCEEDED(CoInitializeEx(nullptr, COINIT_MULTITHREADED))) {}
  ~Com() { if (owned) CoUninitialize(); }
};

std::wstring Prop(IPropertyStore* store, const PROPERTYKEY& key) {
  PROPVARIANT v;
  PropVariantInit(&v);
  std::wstring out;
  if (SUCCEEDED(store->GetValue(key, &v)) && v.vt != VT_EMPTY) {
    PWSTR s = nullptr;
    if (SUCCEEDED(PropVariantToStringAlloc(v, &s)) && s) {
      out = s;
      CoTaskMemFree(s);
    }
  }
  PropVariantClear(&v);
  // Tabs and newlines separate the fields we hand back.
  for (auto& c : out) if (c == L'\t' || c == L'\n' || c == L'\r') c = L' ';
  return out;
}

}  // namespace

// Writes "title\tartist\talbum\talbumArtist\tdurationMs" into out (cap wchar_ts).
// Returns 0 on success.
extern "C" __declspec(dllexport) int lumora_shell_tags(const wchar_t* in, wchar_t* out, int cap) {
  if (!in || !out || cap < 8) return -1;
  Com com;
  IPropertyStore* store = nullptr;
  if (FAILED(SHGetPropertyStoreFromParsingName(in, nullptr, GPS_DEFAULT, IID_PPV_ARGS(&store)))) return -2;
  std::wstring s = Prop(store, PKEY_Title) + L"\t" + Prop(store, PKEY_Music_Artist) + L"\t" +
                   Prop(store, PKEY_Music_AlbumTitle) + L"\t" + Prop(store, PKEY_Music_AlbumArtist) + L"\t";
  PROPVARIANT d;
  PropVariantInit(&d);
  ULONGLONG hundredNs = 0;
  if (SUCCEEDED(store->GetValue(PKEY_Media_Duration, &d))) PropVariantToUInt64(d, &hundredNs);
  PropVariantClear(&d);
  s += std::to_wstring(hundredNs / 10000);
  SafeRelease(&store);
  if ((int)s.size() >= cap) s.resize(cap - 1);
  wcsncpy_s(out, cap, s.c_str(), _TRUNCATE);
  return 0;
}

// Saves the song's own cover (never a generic icon) as a PNG. Returns 0 on success.
extern "C" __declspec(dllexport) int lumora_shell_cover(const wchar_t* in, const wchar_t* outPng, int size) {
  if (!in || !outPng || size < 16 || size > 2048) return -1;
  Com com;
  IShellItemImageFactory* factory = nullptr;
  IWICImagingFactory* wic = nullptr;
  IWICBitmap* bmp = nullptr;
  IWICStream* stream = nullptr;
  IWICBitmapEncoder* enc = nullptr;
  IWICBitmapFrameEncode* frame = nullptr;
  HBITMAP hbmp = nullptr;
  int rc = -2;
  do {
    if (FAILED(SHCreateItemFromParsingName(in, nullptr, IID_PPV_ARGS(&factory)))) break;
    // THUMBNAILONLY: fail instead of returning the file-type icon when there is no art.
    if (FAILED(factory->GetImage({size, size}, SIIGBF_THUMBNAILONLY | SIIGBF_BIGGERSIZEOK, &hbmp)) || !hbmp) break;
    if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&wic)))) break;
    if (FAILED(wic->CreateBitmapFromHBITMAP(hbmp, nullptr, WICBitmapIgnoreAlpha, &bmp))) break;
    UINT w = 0, h = 0;
    bmp->GetSize(&w, &h);
    if (w < 16 || h < 16) break;
    if (FAILED(wic->CreateStream(&stream))) break;
    if (FAILED(stream->InitializeFromFilename(outPng, GENERIC_WRITE))) break;
    if (FAILED(wic->CreateEncoder(GUID_ContainerFormatPng, nullptr, &enc))) break;
    if (FAILED(enc->Initialize(stream, WICBitmapEncoderNoCache))) break;
    if (FAILED(enc->CreateNewFrame(&frame, nullptr))) break;
    if (FAILED(frame->Initialize(nullptr))) break;
    if (FAILED(frame->WriteSource(bmp, nullptr))) break;
    if (FAILED(frame->Commit()) || FAILED(enc->Commit())) break;
    rc = 0;
  } while (false);
  SafeRelease(&frame);
  SafeRelease(&enc);
  SafeRelease(&stream);
  SafeRelease(&bmp);
  SafeRelease(&wic);
  SafeRelease(&factory);
  if (hbmp) DeleteObject(hbmp);
  if (rc != 0) DeleteFileW(outPng);
  return rc;
}
