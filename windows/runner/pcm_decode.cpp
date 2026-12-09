// Decodes any audio file Windows can play into a tiny mono 16-bit PCM file
// for Lumora's beat map. Called from Dart through FFI (in a background isolate).
//
// Output: int32 sample rate, int32 channel count (always 1), then int16 samples.
#include <windows.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>

#include <cstdint>
#include <cstdio>
#include <vector>

template <class T> static void SafeRelease(T** p) {
  if (*p) { (*p)->Release(); *p = nullptr; }
}

extern "C" __declspec(dllexport) int lumora_decode_pcm(const wchar_t* in, const wchar_t* out) {
  const bool com = SUCCEEDED(CoInitializeEx(nullptr, COINIT_MULTITHREADED));
  if (FAILED(MFStartup(MF_VERSION, MFSTARTUP_LITE))) return -1;
  IMFSourceReader* reader = nullptr;
  IMFMediaType* want = nullptr;
  IMFMediaType* got = nullptr;
  int rc = -2;
  FILE* f = nullptr;
  do {
    if (FAILED(MFCreateSourceReaderFromURL(in, nullptr, &reader))) break;
    reader->SetStreamSelection((DWORD)MF_SOURCE_READER_ALL_STREAMS, FALSE);
    reader->SetStreamSelection((DWORD)MF_SOURCE_READER_FIRST_AUDIO_STREAM, TRUE);
    MFCreateMediaType(&want);
    want->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
    want->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_PCM);
    want->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
    if (FAILED(reader->SetCurrentMediaType((DWORD)MF_SOURCE_READER_FIRST_AUDIO_STREAM, nullptr, want))) { rc = -3; break; }
    if (FAILED(reader->GetCurrentMediaType((DWORD)MF_SOURCE_READER_FIRST_AUDIO_STREAM, &got))) break;
    GUID sub = {};
    got->GetGUID(MF_MT_SUBTYPE, &sub);
    if (sub != MFAudioFormat_PCM || MFGetAttributeUINT32(got, MF_MT_AUDIO_BITS_PER_SAMPLE, 0) != 16) { rc = -5; break; }
    const UINT32 rate = MFGetAttributeUINT32(got, MF_MT_AUDIO_SAMPLES_PER_SECOND, 0);
    const UINT32 ch = MFGetAttributeUINT32(got, MF_MT_AUDIO_NUM_CHANNELS, 0);
    if (ch == 0 || ch > 32 || rate < 2000 || rate > 768000) { rc = -6; break; }
    // Average blocks of `step` mono samples down to roughly 8 kHz.
    const UINT32 step = rate >= 16000 ? rate / 8000 : 1;
    const int32_t header[2] = {(int32_t)(rate / step), 1};
    if (_wfopen_s(&f, out, L"wb") != 0 || !f) { rc = -4; break; }
    fwrite(header, sizeof(header), 1, f);
    std::vector<int16_t> buf;
    buf.reserve(8192);
    int64_t acc = 0;
    UINT32 n = 0;
    // Same cap as Dart's maxAnalysedMinutes: audiobooks and mixes stay small.
    const uint64_t maxOut = (uint64_t)(rate / step) * 60 * 30;
    uint64_t written = 0;
    int empty = 0;
    for (;;) {
      DWORD flags = 0;
      IMFSample* sample = nullptr;
      if (FAILED(reader->ReadSample((DWORD)MF_SOURCE_READER_FIRST_AUDIO_STREAM, 0, nullptr, &flags, nullptr, &sample))) break;
      if (flags & (MF_SOURCE_READERF_ENDOFSTREAM | MF_SOURCE_READERF_ERROR)) { SafeRelease(&sample); break; }
      if (!sample) {
        if (++empty > 10000) break;  // a decoder that never ends: give up
        continue;
      }
      empty = 0;
      IMFMediaBuffer* mb = nullptr;
      if (SUCCEEDED(sample->ConvertToContiguousBuffer(&mb))) {
        BYTE* data = nullptr;
        DWORD len = 0;
        if (SUCCEEDED(mb->Lock(&data, nullptr, &len))) {
          const int16_t* s = reinterpret_cast<const int16_t*>(data);
          const DWORD frames = len / 2 / ch;
          for (DWORD i = 0; i < frames; i++) {
            int32_t m = 0;
            for (UINT32 c = 0; c < ch; c++) m += s[i * ch + c];
            acc += m / (int32_t)ch;
            if (++n == step) {
              buf.push_back((int16_t)(acc / (int64_t)step));
              acc = 0;
              n = 0;
            }
          }
          mb->Unlock();
        }
        SafeRelease(&mb);
      }
      SafeRelease(&sample);
      if (buf.size() >= 8192) {
        fwrite(buf.data(), 2, buf.size(), f);
        written += buf.size();
        buf.clear();
        if (written >= maxOut) break;
      }
    }
    fwrite(buf.data(), 2, buf.size(), f);
    rc = written + buf.size() > 0 ? 0 : -7;
  } while (false);
  if (f) fclose(f);
  if (rc != 0) _wremove(out);
  SafeRelease(&got);
  SafeRelease(&want);
  SafeRelease(&reader);
  MFShutdown();
  if (com) CoUninitialize();
  return rc;
}
