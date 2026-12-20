#include <cuda_runtime.h>
#include <cstdio>
#include <cstdlib>

#ifndef BLOCKS
#define BLOCKS 256
#endif
#ifndef THREADS
#define THREADS 256
#endif

constexpr int K = 1 << 24;
constexpr int MAX_N = 135000000;
constexpr int TILE = 2 * THREADS;
constexpr int CHUNK = 4096;

static_assert(sizeof(int) == 4, "int must be 32-bit");
static_assert(THREADS >= 32 && THREADS <= 1024 &&
              (THREADS & (THREADS - 1)) == 0, "invalid THREADS");
static_assert(BLOCKS > 0, "invalid BLOCKS");

void fail(const char* message) {
    std::fprintf(stderr, "ERROR: %s\n", message);
    std::exit(0);
}

void check(cudaError_t error) {
    if (error != cudaSuccess)
        fail(cudaGetErrorString(error));
}

__global__ void histogram(const int* data, int* hist, int n) {
    int i = blockIdx.x * blockDim.x + threadIdx.x;
    int step = gridDim.x * blockDim.x;
    for (; i < n; i += step)
        atomicAdd(&hist[data[i]], 1);
}

// Padding for 32 shared-memory banks.
__device__ int padded(int i) {
    return i + (i >> 5) + (i >> 10);
}

// Exclusive Blelloch scan within each tile.
__global__ void scanBlocks(int* data, int* sums, int n, int tiles) {
    __shared__ int s[TILE + (TILE >> 5) + (TILE >> 10)];
    int t = threadIdx.x;

    for (int tile = blockIdx.x; tile < tiles; tile += gridDim.x) {
        int base = tile * TILE;
        int a = base + t;
        int b = a + THREADS;

        s[padded(t)] = a < n ? data[a] : 0;
        s[padded(t + THREADS)] = b < n ? data[b] : 0;
        __syncthreads();

        // Up-sweep: reduction.
        for (int d = 1; d < TILE; d *= 2) {
            int i = (t + 1) * 2 * d - 1;
            if (i < TILE)
                s[padded(i)] += s[padded(i - d)];
            __syncthreads();
        }

        if (t == 0) {
            sums[tile] = s[padded(TILE - 1)];
            s[padded(TILE - 1)] = 0;
        }
        __syncthreads();

        // Down-sweep: propagate exclusive prefix sums.
        for (int d = TILE / 2; d >= 1; d /= 2) {
            int i = (t + 1) * 2 * d - 1;
            if (i < TILE) {
                int x = s[padded(i - d)];
                s[padded(i - d)] = s[padded(i)];
                s[padded(i)] += x;
            }
            __syncthreads();
        }

        if (a < n) data[a] = s[padded(t)];
        if (b < n) data[b] = s[padded(t + THREADS)];
        __syncthreads();
    }
}

__global__ void addOffsets(int* data, const int* sums, int n) {
    int i = blockIdx.x * blockDim.x + threadIdx.x;
    int step = gridDim.x * blockDim.x;
    for (; i < n; i += step)
        data[i] += sums[i / TILE];
}

// Host-side recursion; no dynamic parallelism required.
void scan(int* data, int n) {
    if (n <= 0) return;

    int tiles = (n + TILE - 1) / TILE;
    int* sums;
    check(cudaMalloc(&sums, tiles * sizeof(int)));

    scanBlocks<<<BLOCKS, THREADS>>>(data, sums, n, tiles);
    check(cudaGetLastError());

    if (tiles > 1) {
        scan(sums, tiles);
        addOffsets<<<BLOCKS, THREADS>>>(data, sums, n);
        check(cudaGetLastError());
    }

    check(cudaFree(sums));
}

struct Task {
    int key, begin, end;
};

// Write short runs directly. Split long runs into independent tasks.
__global__ void restore(const int* prefix, int* data, int n,
                        Task* tasks, int* taskCount) {
    int key = blockIdx.x * blockDim.x + threadIdx.x;
    int step = gridDim.x * blockDim.x;

    for (; key < K; key += step) {
        int begin = prefix[key];
        int end = key + 1 < K ? prefix[key + 1] : n;

        if (end - begin <= 1024) {
            for (int i = begin; i < end; ++i)
                data[i] = key;
        } else {
            for (int i = begin; i < end; i += CHUNK) {
                int j = atomicAdd(taskCount, 1);
                int stop = i + CHUNK < end ? i + CHUNK : end;
                tasks[j] = Task{key, i, stop};
            }
        }
    }
}

__global__ void restoreLong(int* data, const Task* tasks,
                            const int* taskCount) {
    for (int j = blockIdx.x; j < *taskCount; j += gridDim.x) {
        Task task = tasks[j];
        for (int i = task.begin + threadIdx.x; i < task.end;
             i += blockDim.x)
            data[i] = task.key;
    }
}

int main() {
    int n;
    if (std::fread(&n, sizeof(int), 1, stdin) != 1 ||
        n < 0 || n > MAX_N)
        fail("invalid array length");
    if (n == 0) return 0;

    size_t bytes = size_t(n) * sizeof(int);
    int* h = static_cast<int*>(std::malloc(bytes));
    if (!h) fail("not enough host memory");
    if (std::fread(h, sizeof(int), n, stdin) != size_t(n))
        fail("invalid input");
    for (int i = 0; i < n; ++i)
        if (h[i] < 0 || h[i] >= K)
            fail("number out of range");

    int *data, *hist, *taskCount;
    Task* tasks;
    size_t capacity = size_t(n / 1025 + n / CHUNK + 1);

    check(cudaMalloc(&data, bytes));
    check(cudaMalloc(&hist, size_t(K) * sizeof(int)));
    check(cudaMalloc(&tasks, capacity * sizeof(Task)));
    check(cudaMalloc(&taskCount, sizeof(int)));
    check(cudaMemcpy(data, h, bytes, cudaMemcpyHostToDevice));
    check(cudaMemset(hist, 0, size_t(K) * sizeof(int)));
    check(cudaMemset(taskCount, 0, sizeof(int)));

    histogram<<<BLOCKS, THREADS>>>(data, hist, n);
    check(cudaGetLastError());
    scan(hist, K);

    restore<<<BLOCKS, THREADS>>>(hist, data, n, tasks, taskCount);
    check(cudaGetLastError());
    restoreLong<<<BLOCKS, THREADS>>>(data, tasks, taskCount);
    check(cudaGetLastError());

    check(cudaMemcpy(h, data, bytes, cudaMemcpyDeviceToHost));
    if (std::fwrite(h, sizeof(int), n, stdout) != size_t(n))
        fail("output error");

    check(cudaFree(taskCount));
    check(cudaFree(tasks));
    check(cudaFree(hist));
    check(cudaFree(data));
    std::free(h);
    return 0;
}
