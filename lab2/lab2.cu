#include <cuda_runtime.h>
#include <cmath>
#include <cstdint>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>

#ifndef GRID_X
#define GRID_X 32
#define GRID_Y 32
#define BLOCK_X 32
#define BLOCK_Y 8
#endif

void check(cudaError_t status) {
    if (status != cudaSuccess)
        throw std::runtime_error(cudaGetErrorString(status));
}

__device__ float brightness(cudaTextureObject_t image, int x, int y) {
    uchar4 p = tex2D<uchar4>(image, x + 0.5f, y + 0.5f);
    return 0.299f * p.x + 0.587f * p.y + 0.114f * p.z;
}

__global__
void prewitt(cudaTextureObject_t image, uchar4* out, int w, int h) {
    int x0 = blockIdx.x * blockDim.x + threadIdx.x;
    int y0 = blockIdx.y * blockDim.y + threadIdx.y;
    int dx = gridDim.x * blockDim.x;
    int dy = gridDim.y * blockDim.y;

    for (int y = y0; y < h; y += dy) {
        for (int x = x0; x < w; x += dx) {
            float tl = brightness(image, x - 1, y - 1);
            float tc = brightness(image, x,     y - 1);
            float tr = brightness(image, x + 1, y - 1);
            float ml = brightness(image, x - 1, y);
            float mr = brightness(image, x + 1, y);
            float bl = brightness(image, x - 1, y + 1);
            float bc = brightness(image, x,     y + 1);
            float br = brightness(image, x + 1, y + 1);

            float gx = (tr + mr + br) - (tl + ml + bl);
            float gy = (bl + bc + br) - (tl + tc + tr);
            unsigned char v = static_cast<unsigned char>(
                fminf(255.0f, sqrtf(gx * gx + gy * gy)));
            out[y * w + x] = make_uchar4(v, v, v, 0);
        }
    }
}

int main() try {
    std::string input, output;
    if (!std::getline(std::cin, input) || !std::getline(std::cin, output))
        throw std::runtime_error("expected input and output paths");
    for (auto* path : {&input, &output}) {
        if (!path->empty() && path->back() == '\r') path->pop_back();
        if (path->empty()) throw std::runtime_error("empty image path");
    }

    std::ifstream in(input, std::ios::binary);
    int32_t w, h;
    if (!in.read(reinterpret_cast<char*>(&w), sizeof(w)) ||
        !in.read(reinterpret_cast<char*>(&h), sizeof(h)) ||
        w <= 0 || h <= 0 || w >= 65536 || h >= 65536 ||
        int64_t(w) * h > 100000000)
        throw std::runtime_error("invalid image header");

    std::vector<uchar4> pixels(size_t(w) * h);
    size_t row = size_t(w) * sizeof(uchar4);
    size_t bytes = row * h;
    if (!in.read(reinterpret_cast<char*>(pixels.data()), bytes))
        throw std::runtime_error("cannot read input pixels");
    in.close();

    cudaArray_t array;
    cudaChannelFormatDesc format = cudaCreateChannelDesc<uchar4>();
    check(cudaMallocArray(&array, &format, w, h));
    check(cudaMemcpy2DToArray(array, 0, 0, pixels.data(), row, row, h,
                             cudaMemcpyHostToDevice));

    cudaResourceDesc resource{};
    resource.resType = cudaResourceTypeArray;
    resource.res.array.array = array;
    cudaTextureDesc texture{};
    texture.addressMode[0] = texture.addressMode[1] = cudaAddressModeClamp;
    texture.filterMode = cudaFilterModePoint;
    texture.readMode = cudaReadModeElementType;
    texture.normalizedCoords = 0;

    cudaTextureObject_t image;
    check(cudaCreateTextureObject(&image, &resource, &texture, nullptr));
    uchar4* result;
    check(cudaMalloc(&result, bytes));

    dim3 grid(GRID_X, GRID_Y), block(BLOCK_X, BLOCK_Y);
    prewitt<<<grid, block>>>(image, result, w, h);
    check(cudaGetLastError());

#ifdef LAB2_TIMING
    cudaEvent_t start, stop;
    check(cudaEventCreate(&start));
    check(cudaEventCreate(&stop));
    for (int run = 0; run < 3; ++run) {
        check(cudaEventRecord(start));
        prewitt<<<grid, block>>>(image, result, w, h);
        check(cudaGetLastError());
        check(cudaEventRecord(stop));
        check(cudaEventSynchronize(stop));
        float ms;
        check(cudaEventElapsedTime(&ms, start, stop));
        std::cerr << "kernel_ms " << ms << '\n';
    }
    check(cudaEventDestroy(start));
    check(cudaEventDestroy(stop));
#endif

    check(cudaMemcpy(pixels.data(), result, bytes, cudaMemcpyDeviceToHost));
    check(cudaFree(result));
    check(cudaDestroyTextureObject(image));
    check(cudaFreeArray(array));

    std::ofstream out(output, std::ios::binary);
    out.write(reinterpret_cast<const char*>(&w), sizeof(w));
    out.write(reinterpret_cast<const char*>(&h), sizeof(h));
    out.write(reinterpret_cast<const char*>(pixels.data()), bytes);
    out.close();
    if (!out)
        throw std::runtime_error("cannot write output file");
    return 0;
} catch (const std::exception& e) {
    std::cerr << "ERROR: " << e.what() << '\n';
    return 0;
}
