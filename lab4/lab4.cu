#include <cmath>
#include <iomanip>
#include <iostream>
#include <stdexcept>
#include <utility>
#include <vector>

#ifndef LAB_CPU
#include <cuda_runtime.h>
#include <thrust/device_vector.h>
#include <thrust/extrema.h>

#ifndef LAB_BLOCKS
#define LAB_BLOCKS 256
#endif
#ifndef LAB_THREADS
#define LAB_THREADS 256
#endif

void check(cudaError_t status) {
    if (status != cudaSuccess)
        throw std::runtime_error(cudaGetErrorString(status));
}

__global__ void absoluteValues(const double* column, double* values, int k, int n) {
    int row = k + blockIdx.x * blockDim.x + threadIdx.x;
    if (row < n)
        values[row] = fabs(column[row]);
}

__global__ void prepare_row(double* matrix, int stride, int n, int k,
                            int pivot_row, double pivot) {
    int col = k + blockIdx.x * blockDim.x + threadIdx.x;
    for (; col < 2 * n; col += blockDim.x * gridDim.x) {
        double* column = matrix + col * stride;
        double value = column[pivot_row];
        column[pivot_row] = column[k];
        column[k] = value / pivot;
    }
}

__global__ void eliminate(double* matrix, int stride, int n, int k) {
    int first_row = blockIdx.x * blockDim.x + threadIdx.x;
    int first_col = k + 1 + blockIdx.y * blockDim.y + threadIdx.y;
    int row_step = blockDim.x * gridDim.x;
    int col_step = blockDim.y * gridDim.y;

    for (int row = first_row; row < n; row += row_step) {
        if (row == k)
            continue;
        // Keep column k intact while other columns use its coefficients.
        double factor = matrix[k * stride + row];
        for (int col = first_col; col < 2 * n; col += col_step) {
            double* column = matrix + col * stride;
            column[row] -= factor * column[k];
        }
    }
}

void invert(std::vector<double>& matrix, int n, int stride) {
    constexpr int grid_x = LAB_BLOCKS < 8 ? LAB_BLOCKS : 8;
    static_assert(LAB_BLOCKS > 0 && LAB_BLOCKS % grid_x == 0,
                  "Use a positive block count divisible by grid_x");
    static_assert(LAB_THREADS >= 32 && LAB_THREADS <= 1024 && LAB_THREADS % 32 == 0,
                  "Use a multiple of 32 threads from 32 to 1024");
    const dim3 blocks(grid_x, LAB_BLOCKS / grid_x);
    const dim3 threads(32, LAB_THREADS / 32);

    thrust::device_vector<double> values(n);
    double* device = nullptr;
    size_t bytes = matrix.size() * sizeof(double);
    check(cudaMalloc(&device, bytes));
    try {
        check(cudaMemcpy(device, matrix.data(), bytes, cudaMemcpyHostToDevice));

        for (int k = 0; k < n; ++k) {
            absoluteValues<<<(n - k + 255) / 256, 256>>>(
                device + k * stride, values.data().get(), k, n);
            check(cudaGetLastError());
            auto best = thrust::max_element(values.begin() + k, values.end());
            int pivot_row = static_cast<int>(best - values.begin());

            double pivot;
            check(cudaMemcpy(&pivot, device + k * stride + pivot_row,
                             sizeof(pivot), cudaMemcpyDeviceToHost));
            if (pivot == 0.0 || !std::isfinite(pivot))
                throw std::runtime_error("no usable pivot");

            prepare_row<<<32, 256>>>(device, stride, n, k, pivot_row, pivot);
            check(cudaGetLastError());
            eliminate<<<blocks, threads>>>(device, stride, n, k);
            check(cudaGetLastError());
        }

        check(cudaMemcpy(matrix.data(), device, bytes, cudaMemcpyDeviceToHost));
    } catch (...) {
        cudaFree(device);
        throw;
    }
    check(cudaFree(device));
}

#else

void invert(std::vector<double>& matrix, int n, int stride) {
    for (int k = 0; k < n; ++k) {
        const double* factors = matrix.data() + k * stride;
        int pivot_row = k;
        for (int row = k + 1; row < n; ++row)
            if (std::abs(factors[row]) > std::abs(factors[pivot_row]))
                pivot_row = row;

        double pivot = factors[pivot_row];
        if (pivot == 0.0 || !std::isfinite(pivot))
            throw std::runtime_error("no usable pivot");

        for (int col = k; col < 2 * n; ++col) {
            double* column = matrix.data() + col * stride;
            std::swap(column[k], column[pivot_row]);
            column[k] /= pivot;
        }

        for (int col = k + 1; col < 2 * n; ++col) {
            double* column = matrix.data() + col * stride;
            for (int row = 0; row < k; ++row)
                column[row] -= factors[row] * column[k];
            for (int row = k + 1; row < n; ++row)
                column[row] -= factors[row] * column[k];
        }
    }
}

#endif

int main() {
    std::ios::sync_with_stdio(false);
    std::cin.tie(nullptr);

    try {
        int n;
        if (!(std::cin >> n) || n < 1 || n > 10000)
            throw std::runtime_error("invalid matrix size");

        int stride = n;
        std::vector<double> matrix(static_cast<size_t>(2 * n) * stride);
        for (int row = 0; row < n; ++row) {
            for (int col = 0; col < n; ++col) {
                double& value = matrix[col * stride + row];
                if (!(std::cin >> value) || !std::isfinite(value))
                    throw std::runtime_error("invalid matrix element");
            }
            matrix[(n + row) * stride + row] = 1.0;
        }

        invert(matrix, n, stride);

        std::cout << std::scientific << std::setprecision(10);
        for (int row = 0; row < n; ++row) {
            for (int col = 0; col < n; ++col) {
                if (col > 0)
                    std::cout << ' ';
                std::cout << matrix[(n + col) * stride + row];
            }
            std::cout << '\n';
        }
    } catch (const std::exception& error) {
        std::cerr << "ERROR: " << error.what() << '\n';
    }
    return 0;
}
