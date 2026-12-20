#include <chrono>
#include <random>
#define main vectorProgram
#include "lab1/lab1.cu"
#undef main
#define main imageProgram
#include "lab3/lab3.cu"
#undef main

template<class T, class CPU, class GPU>
void measure(int lab, vector<T>& input, CPU cpu, GPU gpu) {
    int n = input.size();
    size_t bytes = n * sizeof(T);
    T* device;
    checkCuda(cudaMalloc(&device, bytes));
    cudaEvent_t start, stop;
    checkCuda(cudaEventCreate(&start));
    checkCuda(cudaEventCreate(&stop));
    vector<T> expected(n), result(n);
    for (int t : {0, 32, 128, 256, 512, 1024}) {
        cout << lab << " " << n << " " << t;
        for (int run = 0; run <= 5; ++run) {
            double ms;
            if (t == 0) {
                expected = input;
                auto begin = chrono::steady_clock::now();
                cpu(expected);
                ms = chrono::duration<double, milli>(chrono::steady_clock::now()-begin).count();
            } else {
                checkCuda(cudaMemcpy(device, input.data(), bytes, cudaMemcpyHostToDevice));
                checkCuda(cudaEventRecord(start));
                gpu(device, t);
                checkCuda(cudaGetLastError());
                checkCuda(cudaEventRecord(stop));
                checkCuda(cudaEventSynchronize(stop));
                float time;
                checkCuda(cudaEventElapsedTime(&time, start, stop));
                ms = time;
                checkCuda(cudaMemcpy(result.data(), device, bytes, cudaMemcpyDeviceToHost));
                if (memcmp(expected.data(), result.data(), bytes)) throw runtime_error("mismatch");
            }
            if (run) cout << " " << ms;
        }
        cout << endl;
    }
    checkCuda(cudaEventDestroy(start));
    checkCuda(cudaEventDestroy(stop));
    checkCuda(cudaFree(device));
}

int main() {
    mt19937 rng(42);
    cudaDeviceProp p;
    checkCuda(cudaGetDeviceProperties(&p, 0));
    cerr << p.name << " " << p.major << "." << p.minor << " " << p.multiProcessorCount
         << " " << p.totalGlobalMem << " " << p.maxThreadsPerBlock << " " << p.warpSize << endl;
    for (int n : {32, 65536, 1048576, 33554431}) {
        vector<double> a(n), b(n);
        for (int i=0; i<n; ++i) { a[i]=int(rng()); b[i]=int(rng()); }
        double* db;
        checkCuda(cudaMalloc(&db, n*sizeof(double)));
        checkCuda(cudaMemcpy(db,b.data(),n*sizeof(double),cudaMemcpyHostToDevice));
        measure(1,a,[&](auto& x){
            for (int i=0; i<n; ++i) x[i]=fmin(x[i],b[i]);
        },[&](double* d,int t){ vectorMin<<<(n+t-1)/t,t>>>(d,db,n); });
        checkCuda(cudaFree(db));
    }
    for (int n : {64, 65536, 2073600, 16777216}) {
        vector<Pixel> pixels(n);
        for (auto& x : pixels) x = {uint8_t(rng()),uint8_t(rng()),uint8_t(rng()),255};
        ClassModel models[5];
        for (int j=0; j<5; ++j) models[j]=trainClass(pixels,8,n/8);
        checkCuda(cudaMemcpyToSymbol(deviceModels,models,sizeof(models)));
        measure(3,pixels,[&](auto& x){
            for (auto& v : x) v.a=classifyPixel(v,models,5);
        },[&](Pixel* d,int t){ classifyKernel<<<512,t>>>(d,n,5); });
    }
}
