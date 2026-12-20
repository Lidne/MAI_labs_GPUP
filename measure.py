"""Run from the repository root after build_bench.py."""
import json
import struct
import subprocess
import tempfile
from pathlib import Path

import numpy as np
from PIL import Image


def run(folder, name, data=b'', arg=None):
    command = [f'{folder}/bin/{name}']
    if arg:
        command.append(arg)
    p = subprocess.run(command, input=data, capture_output=True, check=True)
    if b'ERROR' in p.stderr:
        raise RuntimeError(p.stderr.decode())
    return p.stdout, p.stderr.decode().strip()


def save(folder, results):
    print(folder, results, flush=True)
    Path(folder, 'measurements.json').write_text(json.dumps(results, indent=2)+'\n')


def vectors():
    sample, _ = run('lab1','lab1',b'3 1 5 3 4 2 6')
    assert list(map(float,sample.split())) == [1,2,3]
    training = ''.join('8 '+' '.join(f'{x} {y}' for x in range(8))+'\n' for y in range(5))
    out, device = run('lab1','bench',training.encode()*4)
    print(device)
    for lab in ['1','3']:
        rows = {}
        for line in out.decode().splitlines():
            number,n,t,*times = line.split()
            if number == lab:
                rows.setdefault(n,{})[t] = list(map(float,times))
        save('lab'+lab,rows)


def matrices():
    rng = np.random.default_rng(42)
    rows = {}
    for n in [32,256,1024]:
        a = rng.integers(-10,11,(n,n))
        a += np.eye(n,dtype=int)*11*n
        a[[0,1]] = a[[1,0]]
        data = (str(n)+'\n'+' '.join(map(str,a.flat))).encode()
        row = rows[n] = {}
        worst = 0
        for name in ['cpu',128,256,512]:
            times = row[name] = []
            for i in range(3):
                out, ms = run('lab4',name,data)
                times.append(float(ms))
                inv = np.fromstring(out.decode(),sep=' ').reshape(n,n)
                residual = np.linalg.norm(a@inv-np.eye(n),ord=np.inf)
                assert residual < 1e-8
                worst = max(worst,float(residual))
        row['error'] = worst
        print(n,row,flush=True)
    save('lab4',rows)


def sorting():
    rng = np.random.default_rng(42)
    rows = {}
    for n in [1024,1048576,135000000]:
        a = rng.integers(0,2**24,n,dtype='<i4')
        data = struct.pack('<i',n)+a.tobytes()
        a.sort()
        row = rows[n] = {}
        for name in ['cpu',128,256,512]:
            times = row[name] = []
            for i in range(3):
                out, ms = run('lab5',name,data)
                times.append(float(ms))
                assert np.array_equal(a,np.frombuffer(out,'<i4'))
            print(n,name,times,flush=True)
    for a in [[],[0,2**24-1,1,0]+[7]*10000]:
        out,_ = run('lab5','lab5',np.array([len(a),*a],'<i4').tobytes())
        assert np.frombuffer(out,'<i4').tolist()==sorted(a)
    save('lab5',rows)


def example(tmp):
    rng = np.random.default_rng(123)
    palette = np.array([[192,40,55],[25,165,90],[65,105,210],[220,185,40],[145,56,175]])
    y,x = np.indices((8,8))
    labels = (x//4+2*(y//4))
    labels[2:6,2:6] = 4
    pixels = np.zeros((8,8,4),dtype='u1')
    pixels[:,:,:3] = palette[labels]+rng.integers(-12,13,(8,8,3))
    src,dst = tmp/'colors',tmp/'labels'
    header = struct.pack('<ii',8,8)
    src.write_bytes(header+pixels.tobytes())
    lines = [str(src),str(dst),'5']
    for i in range(5):
        points = np.argwhere(labels==i)
        lines.append(str(len(points))+' '+' '.join(f'{x} {y}' for y,x in points))
    run('lab3','lab3','\n'.join(lines).encode())
    raw = dst.read_bytes()
    result = np.frombuffer(raw,'u1',offset=8).reshape(8,8,4)
    assert raw[:8]==header and np.array_equal(result[:,:,:3],pixels[:,:,:3])
    assert np.array_equal(result[:,:,3],labels)
    for name,rgb in [('input',pixels[:,:,:3]),('classes',palette[result[:,:,3]])]:
        image = Image.fromarray(rgb.astype('u1')).resize((256,256),Image.Resampling.NEAREST)
        image.save(f'lab3/assets/{name}.png')

    # Two permutations of one training set must tie for every pixel.
    rgb = [[255,228,34],[243,189,6],[102,168,82],[187,150,81],[205,24,236]]
    src.write_bytes(struct.pack('<ii',5,1)+bytes(c for p in rgb for c in [*p,255]))
    training = '5 0 0 1 0 2 0 3 0 4 0\n5 4 0 3 0 2 0 1 0 0 0'
    run('lab3','lab3',f'{src}\n{dst}\n2\n{training}'.encode())
    assert dst.read_bytes()[11::4] == bytes(5)


def filters(tmp):
    src, dst = tmp/'source image.data', tmp/'filtered image.data'
    image = Image.open('lab2/assets/p4_1.png').convert('RGBA')
    rows = {}
    for w,h in [(64,64),image.size,(1920,1080),(4096,4096)]:
        pixels = np.asarray(image.resize((w,h)))
        header = struct.pack('<ii',w,h)
        src.write_bytes(header+pixels.tobytes())
        lum = np.pad(pixels[:,:,:3] @ np.array([.299,.587,.114]),1,mode='edge')
        gx = sum(lum[i:i+h,2:]-lum[i:i+h,:-2] for i in range(3))
        gy = sum(lum[2:,i:i+w]-lum[:-2,i:i+w] for i in range(3))
        expected = np.minimum(255,np.hypot(gx,gy)).astype(np.int16)
        row = rows[f'{w}×{h}'] = {}
        worst = 0
        for name in ['8_8','32_4','32_8','32_16']:
            _,log = run('lab2',name,f'{src}\n{dst}\n'.encode())
            row[name] = [float(line.split()[1]) for line in log.splitlines()]
            assert len(row[name])==3
            raw = dst.read_bytes()
            assert raw[:8]==header
            result = np.frombuffer(raw,'u1',offset=8).reshape(h,w,4)
            assert not result[:,:,3].any()
            err = int(np.abs(result[:,:,:3]-expected[:,:,None]).max())
            assert err <= 1
            worst = max(worst,err)
            if (w,h)==image.size and name=='32_8':
                Image.fromarray(result[:,:,:3]).save('lab2/assets/p4_2.png')
        row['error'] = worst
    save('lab2',rows)


def render(tmp):
    default,_ = run('kp','kp',arg='--default')
    assert default == Path('kp/scene.txt').read_bytes()
    config = default.decode().splitlines()
    folder = Path('kp/frames')
    folder.mkdir(exist_ok=True)
    config[1] = str(folder/'frame_%d.data')
    out,_ = run('kp','kp','\n'.join(config).encode(),'--gpu')
    frames = [line.split() for line in out.decode().splitlines()]
    assert len(frames)==144
    config[1] = str(tmp/'frame_%d.data')
    reference,_ = run('kp','kp','\n'.join(config).encode(),'--cpu')
    cpu_frames = [line.split() for line in reference.decode().splitlines()]
    assert len(cpu_frames) == len(frames)
    selected = [0,14,29,43,58,72,86,101,115,130]
    for f, (index,ms,rays) in enumerate(frames):
        assert int(index)==f and float(ms)>0 and int(rays)>=640*360*4
        raw = (folder/f'frame_{f}.data').read_bytes()
        assert cpu_frames[f][::2] == [index,rays]
        assert raw == (tmp/f'frame_{f}.data').read_bytes(), f
        assert struct.unpack('<ii',raw[:8])==(640,360)
        image = Image.frombytes('RGBA',(640,360),raw[8:])
        image.save(folder/f'frame_{f}.png')
        if f in selected:
            j = selected.index(f)
            image.convert('RGB').save(f'GPU-reports/coursework/assets/p{6+j//6}_{1+j%6}.jpeg',quality=95)
    video = Path('kp/401_Ермеков_Георгий_Александрович_3.mp4')
    subprocess.run(['ffmpeg','-loglevel','error','-y','-framerate','24','-i',
                    str(folder/'frame_%d.png'),'-frames:v',str(len(frames)),
                    '-c:v','libx264','-crf','17','-pix_fmt','yuv420p','-movflags','+faststart',
                    str(video.with_suffix('.tmp.mp4'))],check=True)
    video.with_suffix('.tmp.mp4').replace(video)
    rows = []
    config[0] = '1'
    for w,s,angle in [(320,1,-1.57),(640,1,-1.57),(640,2,-1.57),
                      (640,4,-1.57),(640,2,0),(640,2,1.57)]:
        config[2] = f'{w} {w*9//16} 55'
        camera = config[3].split()
        camera[2] = str(angle)
        config[3] = ' '.join(camera)
        config[-1] = f'0 {s}'
        row = dict(width=w,ssaa=s,angle=angle)
        for name in ['cpu',64,128,256]:
            times = row[name] = []
            for i in range(6):
                out,_ = run('kp','kp' if name in ('cpu',128) else name,
                            '\n'.join(config).encode(),'--cpu' if name=='cpu' else '--gpu')
                frame,ms,rays = out.split()
                assert int(frame)==0
                if i:
                    times.append(float(ms))
            pixels = np.fromfile(tmp/'frame_0.data','u1',offset=8).reshape(-1,4)
            if name=='cpu':
                row['rays'] = int(rays)
                ref = pixels
            else:
                diff = np.abs(pixels.astype(int)-ref)
                row['max_diff'] = max(row.get('max_diff',0),int(diff.max()))
                row['changed'] = max(row.get('changed',0),int(diff.any(axis=1).sum()))
        rows.append(row)
    save('kp',rows)
    Path('kp/bin/frames.json').write_text(json.dumps(frames))


if __name__ == '__main__':
    vectors()
    with tempfile.TemporaryDirectory() as folder:
        example(Path(folder))
        filters(Path(folder))
        render(Path(folder))
    matrices()
    sorting()
