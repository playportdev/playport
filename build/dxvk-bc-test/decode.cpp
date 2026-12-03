#include "d3d9_bc_decode.h"

#include <array>
#include <cstdlib>
#include <iostream>
#include <vector>

using dxvk::D3D9BcFormat;
using dxvk::DecodeD3D9Bc;

namespace {

using Block = std::array<uint8_t, 16>;

void Require(bool condition, const char* message) {
  if (!condition) {
    std::cerr << message << '\n';
    std::exit(EXIT_FAILURE);
  }
}

void SetColor(uint8_t* block, uint16_t color0, uint16_t color1, uint8_t indices) {
  block[0] = uint8_t(color0);
  block[1] = uint8_t(color0 >> 8);
  block[2] = uint8_t(color1);
  block[3] = uint8_t(color1 >> 8);
  std::fill_n(block + 4, 4, indices);
}

void SetScalar(uint8_t* block, uint8_t value0, uint8_t value1, bool everyIndex) {
  block[0] = value0;
  block[1] = value1;

  uint64_t indices = 0;
  if (everyIndex) {
    for (uint32_t i = 0; i < 16; i++)
      indices |= uint64_t(i % 8) << (3 * i);
  }

  for (uint32_t byte = 0; byte < 6; byte++)
    block[2 + byte] = uint8_t(indices >> (byte * 8));
}

void TestColorFormats() {
  using Rgba = std::array<uint8_t, 4>;
  std::array<Rgba, 16> output;
  Block block = {};

  SetColor(block.data(), 0xf800, 0x001f, 0xe4);
  DecodeD3D9Bc(D3D9BcFormat::Bc1, output.data(), block.data(), 4, 4, 1, 8, 8);
  const std::array<Rgba, 4> opaque = {{
    {255, 0, 0, 255}, {0, 0, 255, 255}, {170, 0, 85, 255}, {85, 0, 170, 255}
  }};
  for (size_t pixel = 0; pixel < output.size(); pixel++)
    Require(output[pixel] == opaque[pixel % 4], "BC1 opaque interpolation");

  SetColor(block.data(), 0x0000, 0xffff, 0xe4);
  DecodeD3D9Bc(D3D9BcFormat::Bc1, output.data(), block.data(), 4, 4, 1, 8, 8);
  const std::array<Rgba, 4> transparent = {{
    {0, 0, 0, 255}, {255, 255, 255, 255}, {128, 128, 128, 255}, {0, 0, 0, 0}
  }};
  for (size_t pixel = 0; pixel < output.size(); pixel++)
    Require(output[pixel] == transparent[pixel % 4], "BC1 punch-through transparency");

  SetColor(block.data() + 8, 0x001f, 0xf800, 0xe4);
  for (size_t row = 0; row < 4; row++) {
    block[2 * row] = 0x10;
    block[2 * row + 1] = 0xf7;
  }
  DecodeD3D9Bc(D3D9BcFormat::Bc2, output.data(), block.data(), 4, 4, 1, 16, 16);
  const std::array<Rgba, 4> explicitAlpha = {{
    {0, 0, 255, 0}, {255, 0, 0, 17}, {85, 0, 170, 119}, {170, 0, 85, 255}
  }};
  for (size_t pixel = 0; pixel < output.size(); pixel++)
    Require(output[pixel] == explicitAlpha[pixel % 4], "BC2 explicit alpha and opaque colors");

  SetScalar(block.data(), 140, 0, true);
  DecodeD3D9Bc(D3D9BcFormat::Bc3, output.data(), block.data(), 4, 4, 1, 16, 16);
  const std::array<uint8_t, 8> alpha = {140, 0, 120, 100, 80, 60, 40, 20};
  for (size_t pixel = 0; pixel < output.size(); pixel++) {
    Rgba expected = explicitAlpha[pixel % 4];
    expected[3] = alpha[pixel % 8];
    Require(output[pixel] == expected, "BC3 interpolated alpha and opaque colors");
  }
}

void TestScalarFormats() {
  Block block = {};
  std::array<uint8_t, 32> output;
  const std::array<uint8_t, 8> red = {20, 120, 40, 60, 80, 100, 0, 255};
  const std::array<uint8_t, 8> green = {140, 0, 120, 100, 80, 60, 40, 20};
  SetScalar(block.data(), red[0], red[1], true);
  SetScalar(block.data() + 8, green[0], green[1], true);

  DecodeD3D9Bc(D3D9BcFormat::Bc4, output.data(), block.data(), 4, 4, 1, 8, 8);
  for (size_t pixel = 0; pixel < 16; pixel++)
    Require(output[pixel] == red[pixel % 8], "BC4 interpolation and reserved endpoint indices");

  DecodeD3D9Bc(D3D9BcFormat::Bc5, output.data(), block.data(), 4, 4, 1, 16, 16);
  for (size_t pixel = 0; pixel < 16; pixel++) {
    Require(output[2 * pixel] == red[pixel % 8], "BC5 red component");
    Require(output[2 * pixel + 1] == green[pixel % 8], "BC5 green component");
  }
}

std::array<uint8_t, 4> FillBlock(D3D9BcFormat format, uint8_t* block, uint8_t id) {
  if (format == D3D9BcFormat::Bc4 || format == D3D9BcFormat::Bc5) {
    SetScalar(block, id, 0, false);
    if (format == D3D9BcFormat::Bc5)
      SetScalar(block + 8, uint8_t(100 + id), 0, false);
    return {id, uint8_t(100 + id), 0, 0};
  }

  uint8_t* color = format == D3D9BcFormat::Bc1 ? block : block + 8;
  SetColor(color, 0xf800, 0x001f, id % 2 ? 0x55 : 0x00);
  uint8_t alpha = 255;
  if (format == D3D9BcFormat::Bc2) {
    std::fill_n(block, 8, 0x11 * id);
    alpha = 17 * id;
  } else if (format == D3D9BcFormat::Bc3) {
    SetScalar(block, id, 0, false);
    alpha = id;
  }
  return id % 2 ? std::array<uint8_t, 4>{0, 0, 255, alpha}
                : std::array<uint8_t, 4>{255, 0, 0, alpha};
}

void TestRegions(D3D9BcFormat format, uint32_t width, uint32_t height, uint32_t depth) {
  const uint32_t bytesPerPixel = dxvk::GetD3D9BcBytesPerPixel(format);
  const uint32_t blockSize = format == D3D9BcFormat::Bc1 || format == D3D9BcFormat::Bc4 ? 8 : 16;
  const uint64_t rowPitch = 3 * blockSize + 1;
  const uint64_t slicePitch = 3 * rowPitch + 3;
  std::vector<uint8_t> source(1 + rowPitch + blockSize + depth * slicePitch, 0xff);
  uint8_t* const region = source.data() + 1 + rowPitch + blockSize;
  std::array<std::array<uint8_t, 4>, 8> expected;

  for (uint32_t z = 0; z < depth; z++) {
    for (uint32_t y = 0; y < (height + 3) / 4; y++) {
      for (uint32_t x = 0; x < (width + 3) / 4; x++) {
        const uint32_t blockIndex = 4 * z + 2 * y + x;
        expected[blockIndex] = FillBlock(format,
          region + z * slicePitch + y * rowPitch + x * blockSize, uint8_t(blockIndex + 1));
      }
    }
  }

  // An unaligned destination with a guard on each side catches writes past a
  // partial edge or mip. The padding between source rows and slices is unused.
  std::vector<uint8_t> output(2 + width * height * depth * bytesPerPixel, 0xee);
  DecodeD3D9Bc(format, output.data() + 1, region, width, height, depth, rowPitch, slicePitch);
  Require(output.front() == 0xee && output.back() == 0xee, "overwrite outside decoded region");

  for (uint32_t z = 0; z < depth; z++) {
    for (uint32_t y = 0; y < height; y++) {
      for (uint32_t x = 0; x < width; x++) {
        const size_t offset = 1 + ((z * height + y) * width + x) * bytesPerPixel;
        const auto& pixel = expected[4 * z + 2 * (y / 4) + x / 4];
        Require(std::equal(pixel.begin(), pixel.begin() + bytesPerPixel, output.begin() + offset),
                "pitched, partial-size subresource decode");
      }
    }
  }
}

} // namespace

int main() {
  TestColorFormats();
  TestScalarFormats();
  for (auto format : {D3D9BcFormat::Bc1, D3D9BcFormat::Bc2, D3D9BcFormat::Bc3,
                      D3D9BcFormat::Bc4, D3D9BcFormat::Bc5}) {
    TestRegions(format, 7, 6, 2);
    TestRegions(format, 2, 2, 1);
    TestRegions(format, 1, 1, 1);
  }
  std::cout << "DXVK BC1–BC5 decoder checks passed\n";
}
