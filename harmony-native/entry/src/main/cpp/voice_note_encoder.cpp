#include <napi/native_api.h>

#include <multimedia/player_framework/native_avbuffer.h>
#include <multimedia/player_framework/native_avbuffer_info.h>
#include <multimedia/player_framework/native_avcodec_audiocodec.h>
#include <multimedia/player_framework/native_avformat.h>
#include <multimedia/player_framework/native_avmuxer.h>

#include <algorithm>
#include <array>
#include <cstdint>
#include <cstring>
#include <dlfcn.h>
#include <fcntl.h>
#include <fstream>
#include <string>
#include <unistd.h>
#include <vector>

namespace {

constexpr int32_t kSampleRate = 16000;
constexpr int32_t kChannels = 1;
constexpr size_t kSamplesPerAacFrame = 1024;
constexpr size_t kBytesPerPcmSample = 2;
constexpr size_t kAacFrameBytes = kSamplesPerAacFrame * kBytesPerPcmSample * kChannels;
constexpr size_t kCaptureChunkBytes = 640 * kBytesPerPcmSample * kChannels;

class AacM4aEncoder {
public:
  AacM4aEncoder(const std::string& outputPath, int32_t bitRate) : outputPath_(outputPath), bitRate_(bitRate) {}

  ~AacM4aEncoder() {
    if (codec_ != nullptr) {
      if (codecStarted_) OH_AudioCodec_Stop(codec_);
      OH_AudioCodec_Destroy(codec_);
    }
    if (muxer_ != nullptr) {
      if (muxerStarted_) OH_AVMuxer_Stop(muxer_);
      OH_AVMuxer_Destroy(muxer_);
    }
    if (fd_ >= 0) close(fd_);
  }

  bool encode(const std::string& pcmPath) {
    std::ifstream input(pcmPath, std::ios::binary);
    if (!input || !initialize()) return false;

    std::array<uint8_t, kCaptureChunkBytes> chunk{};
    std::vector<uint8_t> pending;
    pending.reserve(kAacFrameBytes + kCaptureChunkBytes);
    while (input) {
      input.read(reinterpret_cast<char*>(chunk.data()), static_cast<std::streamsize>(chunk.size()));
      const auto count = static_cast<size_t>(input.gcount());
      if (count == 0) break;
      pending.insert(pending.end(), chunk.begin(), chunk.begin() + static_cast<std::ptrdiff_t>(count));
      while (pending.size() >= kAacFrameBytes) {
    if (!pushPcmFrame(pending.data(), kAacFrameBytes)) return false;
        pending.erase(pending.begin(), pending.begin() + static_cast<std::ptrdiff_t>(kAacFrameBytes));
      }
    }
    if (input.bad() || (frameCount_ == 0 && pending.empty())) return false;

    // AAC-LC consumes 1024 samples per frame. Zero-pad only the last partial
    // PCM frame; a separate EOS input then flushes the encoder's delayed data.
    if (!pending.empty()) {
      std::array<uint8_t, kAacFrameBytes> last{};
      std::copy(pending.begin(), pending.end(), last.begin());
      if (!pushPcmFrame(last.data(), last.size())) return false;
    }
    if (!pushEos() || !drainToEos() || !muxerStarted_) return false;
    if (OH_AVMuxer_Stop(muxer_) != AV_ERR_OK) return false;
    muxerStarted_ = false;
    return true;
  }

private:
  using QueryInputBufferFunction = OH_AVErrCode (*)(OH_AVCodec*, uint32_t*, int64_t);
  using GetInputBufferFunction = OH_AVBuffer* (*)(OH_AVCodec*, uint32_t);
  using QueryOutputBufferFunction = OH_AVErrCode (*)(OH_AVCodec*, uint32_t*, int64_t);
  using GetOutputBufferFunction = OH_AVBuffer* (*)(OH_AVCodec*, uint32_t);

  bool resolveSynchronousApi() {
    // The blocking buffer-query API first shipped in API 20, while the app's
    // compatibleSdkVersion is API 15. Resolve these symbols at runtime so the
    // NAPI library still loads on API 15; the ETS recorder keeps its prior WAV
    // path when this AAC encoder is unavailable there.
    queryInputBuffer_ = reinterpret_cast<QueryInputBufferFunction>(dlsym(RTLD_DEFAULT, "OH_AudioCodec_QueryInputBuffer"));
    getInputBuffer_ = reinterpret_cast<GetInputBufferFunction>(dlsym(RTLD_DEFAULT, "OH_AudioCodec_GetInputBuffer"));
    queryOutputBuffer_ = reinterpret_cast<QueryOutputBufferFunction>(dlsym(RTLD_DEFAULT, "OH_AudioCodec_QueryOutputBuffer"));
    getOutputBuffer_ = reinterpret_cast<GetOutputBufferFunction>(dlsym(RTLD_DEFAULT, "OH_AudioCodec_GetOutputBuffer"));
    return queryInputBuffer_ != nullptr && getInputBuffer_ != nullptr &&
      queryOutputBuffer_ != nullptr && getOutputBuffer_ != nullptr;
  }

  bool initialize() {
    if (!resolveSynchronousApi()) return false;
    fd_ = open(outputPath_.c_str(), O_CREAT | O_TRUNC | O_RDWR | O_CLOEXEC, 0600);
    if (fd_ < 0) return false;
    muxer_ = OH_AVMuxer_Create(fd_, AV_OUTPUT_FORMAT_M4A);
    codec_ = OH_AudioCodec_CreateByMime(OH_AVCODEC_MIMETYPE_AUDIO_AAC, true);
    if (muxer_ == nullptr || codec_ == nullptr) return false;

    OH_AVFormat* format = OH_AVFormat_CreateAudioFormat(OH_AVCODEC_MIMETYPE_AUDIO_AAC, kSampleRate, kChannels);
    if (format == nullptr) return false;
    const bool formatReady = OH_AVFormat_SetIntValue(format, OH_MD_KEY_ENABLE_SYNC_MODE, 1) &&
      OH_AVFormat_SetIntValue(format, OH_MD_KEY_AUDIO_SAMPLE_FORMAT, SAMPLE_S16LE) &&
      OH_AVFormat_SetIntValue(format, OH_MD_KEY_PROFILE, AAC_PROFILE_LC) &&
      OH_AVFormat_SetLongValue(format, OH_MD_KEY_BITRATE, bitRate_);
    const OH_AVErrCode configured = formatReady ? OH_AudioCodec_Configure(codec_, format) : AV_ERR_INVALID_VAL;
    OH_AVFormat_Destroy(format);
    if (configured != AV_ERR_OK || OH_AudioCodec_Prepare(codec_) != AV_ERR_OK ||
        OH_AudioCodec_Start(codec_) != AV_ERR_OK) {
      return false;
    }
    codecStarted_ = true;
    return true;
  }

  int64_t framePtsUs() const {
    return static_cast<int64_t>(frameCount_) * static_cast<int64_t>(kSamplesPerAacFrame) * 1000000LL / kSampleRate;
  }

  bool pushPcmFrame(const uint8_t* bytes, size_t size) {
    uint32_t index = 0;
    if (queryInputBuffer_(codec_, &index, 200000) != AV_ERR_OK) return false;
    OH_AVBuffer* buffer = getInputBuffer_(codec_, index);
    if (buffer == nullptr) return false;
    uint8_t* address = OH_AVBuffer_GetAddr(buffer);
    const int32_t capacity = OH_AVBuffer_GetCapacity(buffer);
    if (address == nullptr || capacity < 0 || size > static_cast<size_t>(capacity)) return false;
    if (size > 0) std::memcpy(address, bytes, size);
    OH_AVCodecBufferAttr attr = { framePtsUs(), static_cast<int32_t>(size), 0, AVCODEC_BUFFER_FLAGS_NONE };
    if (OH_AVBuffer_SetBufferAttr(buffer, &attr) != AV_ERR_OK ||
        OH_AudioCodec_PushInputBuffer(codec_, index) != AV_ERR_OK) {
      return false;
    }
    frameCount_++;
    return drainAvailable();
  }

  bool pushEos() {
    uint32_t index = 0;
    if (queryInputBuffer_(codec_, &index, 200000) != AV_ERR_OK) return false;
    OH_AVBuffer* buffer = getInputBuffer_(codec_, index);
    if (buffer == nullptr) return false;
    OH_AVCodecBufferAttr attr = { framePtsUs(), 0, 0, AVCODEC_BUFFER_FLAGS_EOS };
    return OH_AVBuffer_SetBufferAttr(buffer, &attr) == AV_ERR_OK &&
      OH_AudioCodec_PushInputBuffer(codec_, index) == AV_ERR_OK;
  }

  bool ensureMuxerTrack() {
    if (muxerStarted_) return true;
    OH_AVFormat* format = OH_AudioCodec_GetOutputDescription(codec_);
    if (format == nullptr) return false;
    const OH_AVErrCode added = OH_AVMuxer_AddTrack(muxer_, &trackIndex_, format);
    OH_AVFormat_Destroy(format);
    if (added != AV_ERR_OK || OH_AVMuxer_Start(muxer_) != AV_ERR_OK) return false;
    muxerStarted_ = true;
    return true;
  }

  bool drainOne(int64_t timeoutUs, bool* eos) {
    uint32_t index = 0;
    const OH_AVErrCode queried = queryOutputBuffer_(codec_, &index, timeoutUs);
    if (queried == AV_ERR_TRY_AGAIN_LATER) return true;
    if (queried == AV_ERR_STREAM_CHANGED) return ensureMuxerTrack();
    if (queried != AV_ERR_OK) return false;

    OH_AVBuffer* buffer = getOutputBuffer_(codec_, index);
    if (buffer == nullptr) return false;
    OH_AVCodecBufferAttr attr = {};
    bool written = OH_AVBuffer_GetBufferAttr(buffer, &attr) == AV_ERR_OK;
    if (written && muxerStarted_ && attr.size > 0 && (attr.flags & AVCODEC_BUFFER_FLAGS_CODEC_DATA) == 0) {
      written = OH_AVMuxer_WriteSampleBuffer(muxer_, static_cast<uint32_t>(trackIndex_), buffer) == AV_ERR_OK;
    }
    if ((attr.flags & AVCODEC_BUFFER_FLAGS_EOS) != 0 && eos != nullptr) *eos = true;
    const OH_AVErrCode freed = OH_AudioCodec_FreeOutputBuffer(codec_, index);
    return written && freed == AV_ERR_OK;
  }

  bool drainAvailable() {
    for (size_t count = 0; count < 128; count++) {
      uint32_t index = 0;
      const OH_AVErrCode queried = queryOutputBuffer_(codec_, &index, 10000);
      if (queried == AV_ERR_TRY_AGAIN_LATER) return true;
      if (queried == AV_ERR_STREAM_CHANGED) {
        if (!ensureMuxerTrack()) return false;
        continue;
      }
      if (queried != AV_ERR_OK) return false;

      OH_AVBuffer* buffer = getOutputBuffer_(codec_, index);
      if (buffer == nullptr) return false;
      OH_AVCodecBufferAttr attr = {};
      bool written = OH_AVBuffer_GetBufferAttr(buffer, &attr) == AV_ERR_OK;
      if (written && muxerStarted_ && attr.size > 0 && (attr.flags & AVCODEC_BUFFER_FLAGS_CODEC_DATA) == 0) {
        written = OH_AVMuxer_WriteSampleBuffer(muxer_, static_cast<uint32_t>(trackIndex_), buffer) == AV_ERR_OK;
      }
      const bool eos = (attr.flags & AVCODEC_BUFFER_FLAGS_EOS) != 0;
      const OH_AVErrCode freed = OH_AudioCodec_FreeOutputBuffer(codec_, index);
      if (!written || freed != AV_ERR_OK) return false;
      if (eos) {
        eosSeen_ = true;
        return true;
      }
    }
    return true;
  }

  bool drainToEos() {
    for (size_t count = 0; count < 240 && !eosSeen_; count++) {
      bool eos = false;
      if (!drainOne(50000, &eos)) return false;
      if (eos) eosSeen_ = true;
    }
    return eosSeen_;
  }

  std::string outputPath_;
  int32_t bitRate_;
  int fd_ = -1;
  OH_AVCodec* codec_ = nullptr;
  OH_AVMuxer* muxer_ = nullptr;
  int32_t trackIndex_ = -1;
  size_t frameCount_ = 0;
  QueryInputBufferFunction queryInputBuffer_ = nullptr;
  GetInputBufferFunction getInputBuffer_ = nullptr;
  QueryOutputBufferFunction queryOutputBuffer_ = nullptr;
  GetOutputBufferFunction getOutputBuffer_ = nullptr;
  bool codecStarted_ = false;
  bool muxerStarted_ = false;
  bool eosSeen_ = false;
};

struct EncodeRequest {
  napi_async_work work = nullptr;
  napi_deferred deferred = nullptr;
  std::string pcmPath;
  std::string outputPath;
  int32_t bitRate = 32000;
  bool ok = false;
};

bool readString(napi_env env, napi_value value, std::string* output) {
  size_t length = 0;
  if (napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok) return false;
  std::vector<char> buffer(length + 1);
  size_t copied = 0;
  if (napi_get_value_string_utf8(env, value, buffer.data(), buffer.size(), &copied) != napi_ok) return false;
  output->assign(buffer.data(), copied);
  return !output->empty();
}

void executeEncode(napi_env, void* data) {
  auto* request = static_cast<EncodeRequest*>(data);
  AacM4aEncoder encoder(request->outputPath, request->bitRate);
  request->ok = encoder.encode(request->pcmPath);
  if (!request->ok) unlink(request->outputPath.c_str());
}

void completeEncode(napi_env env, napi_status status, void* data) {
  auto* request = static_cast<EncodeRequest*>(data);
  napi_value result = nullptr;
  napi_get_boolean(env, status == napi_ok && request->ok, &result);
  napi_resolve_deferred(env, request->deferred, result);
  napi_delete_async_work(env, request->work);
  delete request;
}

napi_value encodePcmFile(napi_env env, napi_callback_info info) {
  size_t argc = 3;
  napi_value argv[3] = { nullptr, nullptr, nullptr };
  if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 2) {
    napi_throw_type_error(env, nullptr, "encodePcmFile requires PCM and M4A paths");
    return nullptr;
  }
  auto* request = new EncodeRequest();
  if (!readString(env, argv[0], &request->pcmPath) || !readString(env, argv[1], &request->outputPath)) {
    delete request;
    napi_throw_type_error(env, nullptr, "voice-note paths must be non-empty strings");
    return nullptr;
  }
  if (argc >= 3) {
    int32_t bitRate = 0;
    if (napi_get_value_int32(env, argv[2], &bitRate) != napi_ok || bitRate < 8000 || bitRate > 128000) {
      delete request;
      napi_throw_range_error(env, nullptr, "AAC bit rate must be between 8000 and 128000");
      return nullptr;
    }
    request->bitRate = bitRate;
  }

  napi_value promise = nullptr;
  napi_value resourceName = nullptr;
  if (napi_create_promise(env, &request->deferred, &promise) != napi_ok ||
      napi_create_string_utf8(env, "Encode voice note AAC-LC", NAPI_AUTO_LENGTH, &resourceName) != napi_ok ||
      napi_create_async_work(env, nullptr, resourceName, executeEncode, completeEncode, request, &request->work) != napi_ok ||
      napi_queue_async_work(env, request->work) != napi_ok) {
    if (request->work != nullptr) napi_delete_async_work(env, request->work);
    delete request;
    napi_throw_error(env, nullptr, "could not schedule AAC voice-note encoding");
    return nullptr;
  }
  return promise;
}

napi_value initialize(napi_env env, napi_value exports) {
  napi_property_descriptor properties[] = {
    { "encodePcmFile", nullptr, encodePcmFile, nullptr, nullptr, nullptr, napi_default, nullptr }
  };
  napi_define_properties(env, exports, sizeof(properties) / sizeof(properties[0]), properties);
  return exports;
}

} // namespace

NAPI_MODULE(voice_note_encoder, initialize)
