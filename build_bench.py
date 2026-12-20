from pathlib import Path
import subprocess

def build(d, name, *flags, cpu=False, timed=False):
    folder = Path(d)
    path = folder / 'bin'
    path.mkdir(exist_ok=True)
    src = folder / (d+'.cu')
    if timed:
        start, stop = {
            'lab4': ('invert(matrix, n, stride);', 'std::cout << std::scientific'),
            'lab5': ('check(cudaMemset(hist', 'check(cudaMemcpy(h, data'),
        }[d]
        code = src.read_text()
        assert code.count(start) == code.count(stop) == 1
        src = path / 'timed.cu'
        code = code.replace(start, 'auto begin = std::chrono::steady_clock::now();\n    '+start)
        sync = 'check(cudaDeviceSynchronize());' if d == 'lab5' else ''
        code = code.replace(stop, sync+'''
    std::cerr << std::chrono::duration<double, std::milli>(
        std::chrono::steady_clock::now()-begin).count() << std::endl;
    '''+stop)
        src.write_text('#include <chrono>\n#include <iostream>\n'+code)
    tool = ['g++','-x','c++','-march=native'] if cpu else ['nvcc','-arch=sm_86']
    if d == 'kp' and not cpu:
        # Use the same rounding for hit tests on both sides of a triangle edge.
        tool.append('--fmad=false')
    subprocess.run([*tool,'-O3',*flags,src,'-o',path/name], check=True)

if __name__ == '__main__':
    for d in ['lab1','lab2','lab3','lab4','lab5','kp']:
        build(d,d)
    build('lab4','cpu','-DLAB_CPU',cpu=True,timed=True)
    for t in [128,256,512]:
        build('lab4',str(t),f'-DLAB_THREADS={t}',timed=True)
        build('lab5',str(t),f'-DTHREADS={t}',timed=True)
    for g,b in [(8,8),(32,4),(32,8),(32,16)]:
        build('lab2',f'{g}_{b}','-DLAB2_TIMING',f'-DGRID_X={g}',f'-DGRID_Y={g}',
              '-DBLOCK_X=32',f'-DBLOCK_Y={b}')
    for t in [64,256]:
        build('kp',str(t),f'-DBLOCK_SIZE={t}')
    subprocess.run(['nvcc','-arch=sm_86','-O3','bench.cu','-o','lab1/bin/bench'],check=True)
    subprocess.run(['g++','-O3','-march=native','lab5/bench_cpu.cpp','-o','lab5/bin/cpu'],check=True)
