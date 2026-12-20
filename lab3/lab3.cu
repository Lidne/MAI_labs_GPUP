#ifndef CPU_ONLY
#include <cuda_runtime.h>
#define BOTH __host__ __device__
#else
#define BOTH
#endif

#include <cstdint>
#include <fstream>
#include <iostream>
#include <limits>
#include <stdexcept>
#include <string>
#include <vector>

constexpr int maxClasses = 32;
constexpr int maxSamples = 1 << 19;
constexpr std::int64_t maxPixels = 400000000;

struct alignas(4) Pixel {
    unsigned char r, g, b, a;
};
static_assert(sizeof(Pixel) == 4, "RGBA must occupy four bytes");

struct ClassModel {
    double mean[3];
    double inverse[3][3];
};

ClassModel trainClass(const std::vector<Pixel>& image, int width, int height) {
    int sampleCount;
    if (!(std::cin >> sampleCount) || sampleCount < 2 || sampleCount > maxSamples)
        throw std::runtime_error("invalid sample size");

    std::int64_t sum[3] = {};
    std::int64_t products[3][3] = {};
    for (int i = 0; i < sampleCount; ++i) {
        int x, y;
        if (!(std::cin >> x >> y) || x < 0 || x >= width || y < 0 || y >= height)
            throw std::runtime_error("invalid sample coordinates");
        const Pixel p = image[y * width + x];
        const int rgb[3] = {p.r, p.g, p.b};
        for (int row = 0; row < 3; ++row) {
            sum[row] += rgb[row];
            for (int col = row; col < 3; ++col)
                products[row][col] += rgb[row] * rgb[col];
        }
    }

    const long double denominator = static_cast<long double>(sampleCount) * (sampleCount - 1);
    long double cov[3][3] = {};
    for (int row = 0; row < 3; ++row)
        for (int col = row; col < 3; ++col)
            cov[row][col] = (sampleCount * products[row][col] - sum[row] * sum[col])
                          / denominator;

    const long double a = cov[0][0], b = cov[0][1], c = cov[0][2];
    const long double d = cov[1][1], e = cov[1][2], f = cov[2][2];
    const long double adj[3][3] = {
        {d * f - e * e, c * e - b * f, b * e - c * d},
        {c * e - b * f, a * f - c * c, b * c - a * e},
        {b * e - c * d, b * c - a * e, a * d - b * b}
    };
    const long double det = a * adj[0][0] + b * adj[0][1] + c * adj[0][2];
    const long double tolerance = 64 * std::numeric_limits<long double>::epsilon();
    if (det <= tolerance * a * d * f)
        throw std::runtime_error("singular covariance matrix");

    ClassModel model{};
    for (int row = 0; row < 3; ++row) {
        model.mean[row] = static_cast<double>(sum[row]) / sampleCount;
        for (int col = 0; col < 3; ++col)
            model.inverse[row][col] = static_cast<double>(adj[row][col] / det);
    }
    return model;
}

BOTH double distanceSquared(Pixel p, const ClassModel& model) {
    const double x = p.r - model.mean[0];
    const double y = p.g - model.mean[1];
    const double z = p.b - model.mean[2];
    const auto& m = model.inverse;
    return x * (m[0][0] * x + m[0][1] * y + m[0][2] * z)
         + y * (m[1][0] * x + m[1][1] * y + m[1][2] * z)
         + z * (m[2][0] * x + m[2][1] * y + m[2][2] * z);
}

BOTH unsigned char classifyPixel(Pixel p, const ClassModel* models, int classCount) {
    unsigned char bestClass = 0;
    double bestDistance = distanceSquared(p, models[0]);
    for (int j = 1; j < classCount; ++j) {
        const double distance = distanceSquared(p, models[j]);
        if (distance < bestDistance) {
            bestDistance = distance;
            bestClass = static_cast<unsigned char>(j);
        }
    }
    return bestClass;
}

#ifdef CPU_ONLY
void classifyImage(std::vector<Pixel>& image, const ClassModel* models, int classCount) {
    for (Pixel& p : image)
        p.a = classifyPixel(p, models, classCount);
}
#else
__constant__ ClassModel deviceModels[maxClasses];

__global__ void classifyKernel(Pixel* image, int count, int classCount) {
    const int start = blockIdx.x * blockDim.x + threadIdx.x;
    const int step = gridDim.x * blockDim.x;
    for (int i = start; i < count; i += step) {
        Pixel p = image[i];
        p.a = classifyPixel(p, deviceModels, classCount);
        image[i] = p;
    }
}

void checkCuda(cudaError_t status) {
    if (status != cudaSuccess)
        throw std::runtime_error(cudaGetErrorString(status));
}

void classifyImage(std::vector<Pixel>& image, const ClassModel* models, int classCount) {
    const std::size_t bytes = image.size() * sizeof(Pixel);
    checkCuda(cudaMemcpyToSymbol(deviceModels, models, classCount * sizeof(ClassModel)));
    Pixel* deviceImage = nullptr;
    checkCuda(cudaMalloc(&deviceImage, bytes));
    try {
        checkCuda(cudaMemcpy(deviceImage, image.data(), bytes, cudaMemcpyHostToDevice));
        classifyKernel<<<512, 256>>>(deviceImage, static_cast<int>(image.size()), classCount);
        checkCuda(cudaGetLastError());
        checkCuda(cudaMemcpy(image.data(), deviceImage, bytes, cudaMemcpyDeviceToHost));
    } catch (...) {
        cudaFree(deviceImage);
        throw;
    }
    checkCuda(cudaFree(deviceImage));
}
#endif

int main() {
    try {
        std::ios::sync_with_stdio(false);
        std::cin.tie(nullptr);

        std::string inputPath, outputPath;
        int classCount;
        if (!std::getline(std::cin, inputPath) || !std::getline(std::cin, outputPath)
            || !(std::cin >> classCount) || classCount < 1 || classCount > maxClasses)
            throw std::runtime_error("invalid input");
        for (std::string* path : {&inputPath, &outputPath}) {
            if (!path->empty() && path->back() == '\r')
                path->pop_back();
            if (path->empty())
                throw std::runtime_error("empty image path");
        }

        std::ifstream input(inputPath, std::ios::binary);
        std::int32_t width, height;
        if (!input.read(reinterpret_cast<char*>(&width), sizeof(width))
            || !input.read(reinterpret_cast<char*>(&height), sizeof(height))
            || width <= 0 || height <= 0 || std::int64_t{width} * height > maxPixels)
            throw std::runtime_error("invalid image header");

        std::vector<Pixel> image(std::int64_t{width} * height);
        const auto bytes = static_cast<std::streamsize>(image.size() * sizeof(Pixel));
        if (!input.read(reinterpret_cast<char*>(image.data()), bytes))
            throw std::runtime_error("cannot read image pixels");
        input.close();

        ClassModel models[maxClasses];
        for (int j = 0; j < classCount; ++j)
            models[j] = trainClass(image, width, height);
        classifyImage(image, models, classCount);

        std::ofstream output(outputPath, std::ios::binary);
        output.write(reinterpret_cast<const char*>(&width), sizeof(width));
        output.write(reinterpret_cast<const char*>(&height), sizeof(height));
        output.write(reinterpret_cast<const char*>(image.data()), bytes);
        output.close();
        if (!output)
            throw std::runtime_error("cannot write output image");
    } catch (const std::exception& error) {
        std::cerr << "ERROR: " << error.what() << '\n';
    }
    return 0;
}
