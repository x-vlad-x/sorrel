// Sorrel on-device test for the MediaTek V4L2 decoder core that ships inside
// Firefox (dom/media/platforms/mtkv4l2/MtkV4l2Core.cpp, MPL-2.0).
//
// Build on the phone:  tools/diag/mtkvdec-test/build.sh   (g++ -O2, native)
// Usage: mtkvdec_test [options] CLIP.{h264,h265,ivf}
//   --uncached        ION buffers without ION_FLAG_CACHED
//   --no-detile       skip the M21S -> I420 conversion
//   --threads N       N concurrent decoder instances on the same clip
//   --flush-at N      after N output frames: Flush() and restart from AU 0
//   --dump PATH       write the first de-tiled frame as raw I420 (/tmp only)
//   --frames N        stop after N access units
//   --realtime FPS    feed at most FPS access units per second (latency test)
//   --operating-rate N  driver control "Vdec Operating Rate" (decoder clock hint)
//   --priority N      driver control "Vdec Realtime Priority" (-128..1, semantics undocumented)
//   --rate-at F R     set the operating rate R after F output frames (runtime change)
//   --memload MBPS    a CPU thread copies MBPS MB/s (1 MiB memcpy out of 64 MiB) while decoding,
//                     to measure how other memory traffic (de-tiling, texture uploads) slows
//                     the hardware decoder
// Prints per-instance: frames, fps, CPU seconds (whole process), de-tile time.
#include "MtkV4l2Core.h"

#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <time.h>

#include <string>
#include <vector>

using namespace mtkv4l2;

namespace {

struct Clip {
  Codec mCodec;
  uint32_t mWidth = 0, mHeight = 0;
  std::vector<std::vector<uint8_t>> mUnits;
};

double Now() {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return ts.tv_sec + ts.tv_nsec * 1e-9;
}

double CpuSeconds() {
  struct rusage ru;
  getrusage(RUSAGE_SELF, &ru);
  return ru.ru_utime.tv_sec + ru.ru_utime.tv_usec * 1e-6 + ru.ru_stime.tv_sec +
         ru.ru_stime.tv_usec * 1e-6;
}

bool LoadFile(const char* aPath, std::vector<uint8_t>* aOut) {
  FILE* f = fopen(aPath, "rb");
  if (!f) return false;
  uint8_t buf[1 << 16];
  size_t n;
  while ((n = fread(buf, 1, sizeof(buf), f)) > 0) aOut->insert(aOut->end(), buf, buf + n);
  fclose(f);
  return true;
}

// Annex B: one access unit = non-VCL NALs + the following VCL NAL (single
// slice per picture, true for the test clips).
void SplitAnnexB(const std::vector<uint8_t>& d, bool aHevc, Clip* aClip) {
  std::vector<size_t> starts;
  for (size_t i = 0; i + 3 <= d.size(); i++) {
    if (d[i] == 0 && d[i + 1] == 0 && d[i + 2] == 1) {
      starts.push_back(i > 0 && d[i - 1] == 0 ? i - 1 : i);
      i += 2;
    }
  }
  std::vector<uint8_t> pending;
  for (size_t k = 0; k < starts.size(); k++) {
    size_t s = starts[k], e = k + 1 < starts.size() ? starts[k + 1] : d.size();
    size_t p = s + (d[s + 2] == 1 ? 3 : 4);
    uint8_t hdr = d[p];
    bool vcl = aHevc ? ((hdr >> 1) & 0x3f) < 32 : ((hdr & 0x1f) >= 1 && (hdr & 0x1f) <= 5);
    pending.insert(pending.end(), d.begin() + s, d.begin() + e);
    if (vcl) {
      aClip->mUnits.push_back(pending);
      pending.clear();
    }
  }
  if (!pending.empty()) aClip->mUnits.push_back(pending);
}

bool SplitIvf(const std::vector<uint8_t>& d, Clip* aClip) {
  if (d.size() < 32 || memcmp(d.data(), "DKIF", 4)) return false;
  uint16_t hdr = d[6] | (d[7] << 8);
  if (!memcmp(&d[8], "VP90", 4)) aClip->mCodec = Codec::VP9;
  else if (!memcmp(&d[8], "VP80", 4)) aClip->mCodec = Codec::VP8;
  else return false;
  aClip->mWidth = d[12] | (d[13] << 8);
  aClip->mHeight = d[14] | (d[15] << 8);
  size_t off = hdr;
  while (off + 12 <= d.size()) {
    uint32_t sz = d[off] | (d[off + 1] << 8) | (d[off + 2] << 16) | (uint32_t(d[off + 3]) << 24);
    if (off + 12 + sz > d.size()) break;
    aClip->mUnits.emplace_back(d.begin() + off + 12, d.begin() + off + 12 + sz);
    off += 12 + sz;
  }
  return true;
}

struct Args {
  Options mOptions;
  bool mDetile = true;
  int mThreads = 1;
  int mFlushAt = -1;
  const char* mDump = nullptr;
  size_t mMaxUnits = 0;
  double mRealtimeFps = 0;
  uint32_t mRateAtFrame = 0, mRateAt = 0;
  double mMemLoadMBps = 0;
};

struct Result {
  int mId = 0;
  uint32_t mFrames = 0, mCorrupted = 0, mFlushes = 0;
  double mFirstFrame = -1, mWall = 0, mDetile = 0, mRateChangedAt = 0;
  double mMaxLatencyMs = 0, mSumLatencyMs = 0;
  std::string mError;
  PictureInfo mPic;
  uint32_t mCapBufs = 0;
};

const Clip* gClip;
Args gArgs;

void* Run(void* aResult) {
  Result* res = static_cast<Result*>(aResult);
  std::string err;
  std::unique_ptr<Decoder> dec = Decoder::Create("/dev/video1", gClip->mCodec, gClip->mWidth,
                                                 gClip->mHeight, gArgs.mOptions, &err);
  if (!dec) {
    res->mError = err;
    return nullptr;
  }
  std::vector<uint8_t> y, u, v;
  std::vector<double> queuedAt(gClip->mUnits.size() + 1, 0);
  size_t total = gClip->mUnits.size();
  if (gArgs.mMaxUnits && gArgs.mMaxUnits < total) total = gArgs.mMaxUnits;
  size_t next = 0;
  bool draining = false, flushed = false;
  double t0 = Now();
  for (;;) {
    // Feed as much as the decoder takes without blocking.
    while (!draining && next < total) {
      if (gArgs.mRealtimeFps > 0 && Now() - t0 < next / gArgs.mRealtimeFps) break;
      const auto& au = gClip->mUnits[next];
      Status s = dec->Queue(au.data(), au.size(), next + 1, 0);
      if (s == Status::Again) break;
      if (s == Status::Error) {
        res->mError = "Queue: " + dec->LastError();
        goto done;
      }
      queuedAt[next + 1] = Now();
      next++;
    }
    if (!draining && next >= total) {
      if (dec->StartDrain() == Status::Error) {
        res->mError = "StartDrain: " + dec->LastError();
        goto done;
      }
      draining = true;
    }
    Frame f;
    Status s = dec->Dequeue(&f, draining ? 2000 : 5);
    if (s == Status::Eos) break;
    if (s == Status::Again) {
      if (draining) {
        res->mError = "drain timeout";
        break;
      }
      continue;
    }
    if (s == Status::Error) {
      res->mError = "Dequeue: " + dec->LastError();
      goto done;
    }
    if (res->mFirstFrame < 0) {
      res->mFirstFrame = Now() - t0;
      res->mPic = dec->Picture();
      res->mCapBufs = dec->CaptureBufferCount();
    }
    if (f.mCookie && f.mCookie < queuedAt.size()) {
      double lat = (Now() - queuedAt[f.mCookie]) * 1000;
      res->mSumLatencyMs += lat;
      if (lat > res->mMaxLatencyMs) res->mMaxLatencyMs = lat;
    }
    res->mFrames++;
    if (f.mCorrupted) res->mCorrupted++;
    if (gArgs.mDetile) {
      const PictureInfo& p = dec->Picture();
      uint32_t w = p.mVisibleWidth, h = p.mVisibleHeight;
      uint32_t cw = (w + 1) / 2, ch = (h + 1) / 2;
      y.resize(size_t(w) * h);
      u.resize(size_t(cw) * ch);
      v.resize(size_t(cw) * ch);
      double td = Now();
      dec->BeginCpuRead(f.mIndex);
      DetileM21SToI420(f.mData, p.mBytesPerLine, p.mCodedHeight, w, h, y.data(), w, u.data(), cw,
                       v.data(), cw);
      dec->EndCpuRead(f.mIndex);
      res->mDetile += Now() - td;
      if (gArgs.mDump && res->mFrames == 1 && res->mId == 0 && !strncmp(gArgs.mDump, "/tmp/", 5)) {
        FILE* out = fopen(gArgs.mDump, "wb");
        if (out) {
          fwrite(y.data(), 1, y.size(), out);
          fwrite(u.data(), 1, u.size(), out);
          fwrite(v.data(), 1, v.size(), out);
          fclose(out);
        }
      }
    }
    if (dec->Release(f.mIndex) == Status::Error) {
      res->mError = "Release: " + dec->LastError();
      goto done;
    }
    if (gArgs.mRateAtFrame && res->mFrames == gArgs.mRateAtFrame) {
      // operating rate changed while decoding (frames after this one)
      dec->SetPerformanceHints(gArgs.mRateAt, Options::kPriorityUnset);
      res->mRateChangedAt = Now() - t0;
    }
    if (!flushed && gArgs.mFlushAt >= 0 && res->mFrames == uint32_t(gArgs.mFlushAt)) {
      if (dec->Flush() == Status::Error) {
        res->mError = "Flush: " + dec->LastError();
        goto done;
      }
      flushed = true;
      res->mFlushes++;
      next = 0;  // AU 0 is a key frame
    }
  }
done:
  res->mWall = Now() - t0;
  return nullptr;
}

}  // namespace

volatile bool gStopMemLoad = false;
double gMemLoadDone = 0;

// Copies at a fixed rate until gStopMemLoad; the result is the achieved rate in MB/s.
void* MemLoad(void*) {
  const size_t total = 64 << 20, chunk = 1 << 20;
  std::vector<uint8_t> a(total, 1), b(total, 2);
  const double t0 = Now();
  size_t off = 0;
  double copied = 0;
  while (!gStopMemLoad) {
    if (copied < gArgs.mMemLoadMBps * 1e6 * (Now() - t0)) {
      memcpy(b.data() + off, a.data() + off, chunk);
      __asm__ volatile("" ::"r"(b.data()) : "memory");  // keep the copy
      off = (off + chunk) % total;
      copied += chunk;
    } else {
      struct timespec ts = {0, 200000};
      nanosleep(&ts, nullptr);
    }
  }
  gMemLoadDone = copied / 1e6 / (Now() - t0);
  return nullptr;
}

int main(int argc, char** argv) {
  const char* path = nullptr;
  for (int i = 1; i < argc; i++) {
    std::string a = argv[i];
    if (a == "--uncached") gArgs.mOptions.mIonCached = false;
    else if (a == "--no-detile") gArgs.mDetile = false;
    else if (a == "--threads" && i + 1 < argc) gArgs.mThreads = atoi(argv[++i]);
    else if (a == "--flush-at" && i + 1 < argc) gArgs.mFlushAt = atoi(argv[++i]);
    else if (a == "--dump" && i + 1 < argc) gArgs.mDump = argv[++i];
    else if (a == "--frames" && i + 1 < argc) gArgs.mMaxUnits = strtoul(argv[++i], nullptr, 10);
    else if (a == "--realtime" && i + 1 < argc) gArgs.mRealtimeFps = atof(argv[++i]);
    else if (a == "--operating-rate" && i + 1 < argc)
      gArgs.mOptions.mOperatingRate = strtoul(argv[++i], nullptr, 10);
    else if (a == "--priority" && i + 1 < argc)
      gArgs.mOptions.mRealtimePriority = atoi(argv[++i]);
    else if (a == "--rate-at" && i + 2 < argc) {
      gArgs.mRateAtFrame = strtoul(argv[++i], nullptr, 10);
      gArgs.mRateAt = strtoul(argv[++i], nullptr, 10);
    }
    else if (a == "--memload" && i + 1 < argc) gArgs.mMemLoadMBps = atof(argv[++i]);
    else if (a[0] == '-') { fprintf(stderr, "unknown option %s\n", a.c_str()); return 2; }
    else path = argv[i];
  }
  if (!path) {
    fprintf(stderr, "usage: %s [options] CLIP\n", argv[0]);
    return 2;
  }
  DeviceInfo info;
  if (!FindDecoderDevice(&info)) {
    fprintf(stderr, "no mtk-vcodec-dec device\n");
    return 1;
  }
  printf("device %s H264=%d HEVC=%d VP8=%d VP9=%d\n", info.mPath.c_str(), info.mH264, info.mHEVC,
         info.mVP8, info.mVP9);
  std::vector<uint8_t> data;
  if (!LoadFile(path, &data)) {
    perror(path);
    return 1;
  }
  Clip clip;
  std::string p = path;
  if (!SplitIvf(data, &clip)) {
    bool hevc = p.size() > 5 && (p.substr(p.size() - 5) == ".h265" || p.substr(p.size() - 5) == ".hevc");
    clip.mCodec = hevc ? Codec::HEVC : Codec::H264;
    SplitAnnexB(data, hevc, &clip);
  }
  gClip = &clip;
  printf("clip %s codec=%s units=%zu cached=%d detile=%d threads=%d\n", path, CodecName(clip.mCodec),
         clip.mUnits.size(), gArgs.mOptions.mIonCached, gArgs.mDetile, gArgs.mThreads);
  std::vector<Result> results(gArgs.mThreads);
  std::vector<pthread_t> threads(gArgs.mThreads);
  pthread_t memLoad;
  if (gArgs.mMemLoadMBps > 0) pthread_create(&memLoad, nullptr, MemLoad, nullptr);
  double cpu0 = CpuSeconds(), t0 = Now();
  for (int i = 0; i < gArgs.mThreads; i++) {
    results[i].mId = i;
    pthread_create(&threads[i], nullptr, Run, &results[i]);
  }
  for (int i = 0; i < gArgs.mThreads; i++) pthread_join(threads[i], nullptr);
  double wall = Now() - t0, cpu = CpuSeconds() - cpu0;
  if (gArgs.mMemLoadMBps > 0) {
    gStopMemLoad = true;
    pthread_join(memLoad, nullptr);
    printf("memload %.0f MB/s copied (asked %.0f)\n", gMemLoadDone, gArgs.mMemLoadMBps);
  }
  int rc = 0;
  for (const Result& r : results) {
    if (r.mRateChangedAt > 0) {
      // throughput after the runtime rate change
      printf("[%d] rate changed at %.3fs: fps after = %.1f\n", r.mId, r.mRateChangedAt,
             r.mWall > r.mRateChangedAt ? (r.mFrames - gArgs.mRateAtFrame) / (r.mWall - r.mRateChangedAt) : 0);
    }
    printf("[%d] frames=%u corrupted=%u flushes=%u first=%.1fms wall=%.3fs fps=%.1f detile=%.2fms/frame "
           "latency avg=%.1fms max=%.1fms pic=%c%c%c%c %ux%u visible %ux%u bpl=%u size=%u capbufs=%u%s%s\n",
           r.mId, r.mFrames, r.mCorrupted, r.mFlushes, r.mFirstFrame * 1000, r.mWall,
           r.mWall > 0 ? r.mFrames / r.mWall : 0, r.mFrames ? r.mDetile * 1000 / r.mFrames : 0,
           r.mFrames ? r.mSumLatencyMs / r.mFrames : 0, r.mMaxLatencyMs, r.mPic.mFourcc & 0xff,
           (r.mPic.mFourcc >> 8) & 0xff, (r.mPic.mFourcc >> 16) & 0xff, (r.mPic.mFourcc >> 24) & 0xff,
           r.mPic.mCodedWidth, r.mPic.mCodedHeight, r.mPic.mVisibleWidth, r.mPic.mVisibleHeight,
           r.mPic.mBytesPerLine, r.mPic.mSizeImage, r.mCapBufs, r.mError.empty() ? "" : " ERROR: ",
           r.mError.c_str());
    if (!r.mError.empty() || r.mFrames == 0) rc = 1;
  }
  printf("TOTAL wall=%.3fs cpu=%.3fs (%.2f cores)\n", wall, cpu, wall > 0 ? cpu / wall : 0);
  return rc;
}
