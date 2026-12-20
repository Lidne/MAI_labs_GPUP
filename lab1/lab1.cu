
#include <iostream>
#include <vector>
#include <iomanip>
#include <cuda_runtime.h>

using namespace std;

__global__ void vectorMin(double* a, double* b, int n) {
    int i = blockIdx.x * blockDim.x + threadIdx.x;

    if (i < n) {
        a[i] = fmin(a[i], b[i]);
    }
}

int main() {
    ios::sync_with_stdio(false);
    cin.tie(nullptr);

    int n;
    cin >> n;

    vector<double> a(n), b(n);

    for (int i = 0; i < n; i++) cin >> a[i];
    for (int i = 0; i < n; i++) cin >> b[i];

    double *da, *db;
    size_t size = n * sizeof(double);

    cudaMalloc(&da, size);
    cudaMalloc(&db, size);

    cudaMemcpy(da, a.data(), size, cudaMemcpyHostToDevice);
    cudaMemcpy(db, b.data(), size, cudaMemcpyHostToDevice);

    int threads = 256;
    int blocks = (n + threads - 1) / threads;

    vectorMin<<<blocks, threads>>>(da, db, n);

    cudaMemcpy(a.data(), da, size, cudaMemcpyDeviceToHost);

    cout << scientific << setprecision(10);
    for (int i = 0; i < n; i++) {
        cout << a[i] << " ";
    }
    cout << '\n';

    cudaFree(da);
    cudaFree(db);

    return 0;
}
