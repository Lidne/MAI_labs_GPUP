"""Collect Nsight Systems API traces and separate CUDA event timings in WSL."""
import csv
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

import numpy as np


def event_build(folder, tmp, kernels):
    # Instrument a temporary copy. Use a separate process from the Nsight run.
    src = (folder / (folder.name + '.cu')).read_text()
    header = r'''
#include <cuda_runtime.h>
#include <cstdio>
void check(cudaError_t);
struct Events {
    cudaEvent_t start, stop;
    Events() {
        check(cudaEventCreate(&start));
        check(cudaEventCreate(&stop));
    }
    void begin() { check(cudaEventRecord(start)); }
    void end(const char* name) {
        check(cudaEventRecord(stop));
        check(cudaEventSynchronize(stop));
        float ms;
        check(cudaEventElapsedTime(&ms, start, stop));
        std::fprintf(stderr, "%s %.9g\n", name, ms);
    }
    ~Events() { cudaEventDestroy(start); cudaEventDestroy(stop); }
};
'''
    for name in kernels:
        pattern = rf'\b{name}<<<[^;]+;'
        replacement = rf'{{ static Events e; e.begin(); \g<0> e.end("{name}"); }}'
        src, count = re.subn(pattern, replacement, src)
        assert count == 1, name
    source = tmp / 'events.cu'
    source.write_text(header + src)
    exe = tmp / 'events'
    subprocess.run(['nvcc','-O3','-arch=sm_86',source,'-o',exe],check=True)
    return exe


def profile(lab, data, kernels):
    folder = Path(lab)
    version = subprocess.check_output(['nsys','--version'],text=True).split()[4]
    with tempfile.TemporaryDirectory() as name:
        tmp = Path(name)
        trace = tmp / lab
        subprocess.run(['nsys','profile','--trace=cuda-sw','--sample=none',
                        '--cpuctxsw=none','-o',trace,folder/'bin'/lab],
                       input=data,stdout=subprocess.DEVNULL,check=True)
        stats = subprocess.check_output(['nsys','stats','-q','-r','cuda_api_sum',
                                         '--format','csv',trace.with_suffix('.nsys-rep')],text=True)
        api = list(csv.DictReader(stats.splitlines()))
        assert any(row['Name']=='cudaLaunchKernel' for row in api)
        (folder/'nsys_api.csv').write_text(stats)
        shutil.copyfile(trace.with_suffix(".nsys-rep"),folder/'bin'/f'{lab}.nsys-rep')
        exe = event_build(folder,tmp,kernels)
        times = {k:[] for k in kernels}
        for _ in range(3):
            p = subprocess.run([exe],input=data,stdout=subprocess.DEVNULL,
                               stderr=subprocess.PIPE,check=True)
            run = {k:[] for k in kernels}
            for line in p.stderr.decode().splitlines():
                kernel, ms = line.split()
                run[kernel].append(float(ms))
            for k,count in kernels.items():
                assert len(run[k]) == count
                times[k].append(sum(run[k]))
        result = dict(version=version, calls=kernels, ms=times)
        (folder/'profile.json').write_text(json.dumps(result,indent=2)+'\n')
        print(lab,result,flush=True)


if __name__ == '__main__':
    n = 256
    a = np.random.default_rng(42).integers(-10,11,(n,n))
    a += np.eye(n,dtype=int)*11*n
    a[[0,1]] = a[[1,0]]
    profile('lab4', (str(n)+'\n'+' '.join(map(str,a.flat))).encode(),
            dict(absoluteValues=n,prepare_row=n,eliminate=n))
    n = 2**20
    keys = np.random.default_rng(42).integers(0,2**24,n,dtype='<i4')
    profile('lab5',n.to_bytes(4,'little')+keys.tobytes(),
            dict(histogram=1,scanBlocks=3,addOffsets=2,restore=1))
