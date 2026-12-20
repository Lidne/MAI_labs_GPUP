#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <limits>
#include <stdexcept>
#include <string>
#include <vector>

#ifdef __CUDACC__
#include <cuda_runtime.h>
#define HD __host__ __device__
#else
#define HD
#endif

#ifndef BLOCK_SIZE
#define BLOCK_SIZE 128
#endif

constexpr float pi = 3.14159265358979323846f;
constexpr float eps = 1e-4f;

struct Vec {
    float x, y, z;
    HD Vec operator+(Vec b) const { return {x+b.x, y+b.y, z+b.z}; }
    HD Vec operator-(Vec b) const { return {x-b.x, y-b.y, z-b.z}; }
    HD Vec operator*(float s) const { return {x*s, y*s, z*s}; }
};

HD float dot(Vec a, Vec b) { return a.x*b.x + a.y*b.y + a.z*b.z; }
HD Vec cross(Vec a, Vec b) {
    return {a.y*b.z-a.z*b.y, a.z*b.x-a.x*b.z, a.x*b.y-a.y*b.x};
}
HD Vec unit(Vec a) { return a * (1.0f / sqrtf(dot(a, a))); }
HD Vec multiply(Vec a, Vec b) { return {a.x*b.x, a.y*b.y, a.z*b.z}; }

struct Plane { Vec normal; float offset; };
struct Body {
    Vec center, color;
    float radius;
    int count;
    Plane planes[20];
};
struct Scene {
    Body bodies[3];
    Vec floor[4], floorColor, light, lightColor;
};
struct Camera { Vec eye, forward, right, up; float scale; };
struct Ray { Vec origin, direction; };
struct Hit { float t; Vec normal, color; };
struct RGBA { uint8_t r, g, b, a; };
struct Pixel { RGBA rgba; uint32_t rays; };
static_assert(sizeof(RGBA) == 4, "RGBA must contain four bytes");

// Clip a ray against the planes of a convex solid in its local coordinates.
HD bool intersectBody(const Body& body, const Ray& ray, Hit& hit) {
    Vec p = ray.origin - body.center;
    float b = dot(p, ray.direction);
    float c = dot(p, p) - body.radius * body.radius;
    float disc = b*b-c;
    if ((c > 0 && b > 0) || disc < -eps) return false;

    float enter = -1e30f, leave = hit.t;
    int front = -1, back = -1;
    for (int i = 0; i < body.count; ++i) {
        const Plane& plane = body.planes[i];
        float d = dot(plane.normal, ray.direction);
        float h = plane.offset - dot(plane.normal, p);
        if (fabsf(d) < 1e-7f) {
            if (h < -eps) return false;
            continue;
        }
        float t = h / d;
        if (d < 0 && t > enter) { enter = t; front = i; }
        if (d > 0 && t < leave) { leave = t; back = i; }
        if (enter > leave) return false;
    }
    if (front >= 0 && enter > eps && enter < hit.t) {
        hit = {enter, body.planes[front].normal, body.color};
        return true;
    }
    if (back >= 0 && enter <= eps && leave > eps && leave < hit.t) {
        hit = {leave, body.planes[back].normal, body.color};
        return true;
    }
    return false;
}

HD bool intersectTriangle(Vec a, Vec b, Vec c, Vec color, const Ray& ray, Hit& hit) {
    Vec e1 = b-a, e2 = c-a;
    Vec p = cross(ray.direction, e2);
    float det = dot(e1, p);
    if (fabsf(det) < 1e-7f) return false;
    Vec s = ray.origin-a;
    float u = dot(s, p)/det;
    if (u < 0 || u > 1) return false;
    Vec q = cross(s, e1);
    float v = dot(ray.direction, q)/det;
    if (v < 0 || u+v > 1) return false;
    float t = dot(e2, q)/det;
    if (t <= eps || t >= hit.t) return false;
    Vec normal = unit(cross(e1, e2));
    if (det < 0) normal = normal * -1.0f;
    hit = {t, normal, color};
    return true;
}

HD bool intersectFloor(const Scene& s, const Ray& ray, Hit& hit) {
    return intersectTriangle(s.floor[0], s.floor[1], s.floor[2], s.floorColor, ray, hit)
        || intersectTriangle(s.floor[0], s.floor[2], s.floor[3], s.floorColor, ray, hit);
}

HD bool inShadow(const Scene& s, const Ray& ray, float distance) {
    Hit hit{distance, {}, {}};
    for (int i = 0; i < 3; ++i)
        if (intersectBody(s.bodies[i], ray, hit)) return true;
    return intersectFloor(s, ray, hit);
}

HD Vec trace(const Scene& s, const Ray& ray, uint32_t& rays) {
    Hit hit{1e30f, {}, {}};
    bool found = intersectFloor(s, ray, hit);
    for (int i = 0; i < 3; ++i)
        if (intersectBody(s.bodies[i], ray, hit)) found = true;

    if (!found) {
        float k = fminf(1.0f, fmaxf(0.0f, (ray.direction.z+0.44f)*1.45f));
        return Vec{0.007f, 0.012f, 0.024f} * (1-k) + Vec{0.021f, 0.037f, 0.060f} * k;
    }

    Vec point = ray.origin + ray.direction * hit.t;
    Vec normal = hit.normal;
    if (dot(normal, ray.direction) > 0) normal = normal * -1.0f;
    Vec origin = point + normal * (4*eps);
    Vec toLight = s.light - origin;
    float d2 = dot(toLight, toLight);
    Vec result = hit.color * 0.14f;
    if (d2 <= eps*eps) return result;
    float distance = sqrtf(d2);
    Vec lightDir = toLight * (1.0f / distance);
    float cosine = dot(normal, lightDir);
    if (cosine > 0) {
        ++rays;
        if (!inShadow(s, {origin, lightDir}, distance))
            result = result + multiply(hit.color, s.lightColor) * (cosine * 1.22f / (1 + 0.008f*d2));
    }
    return result;
}

HD uint8_t channel(float c) {
    return static_cast<uint8_t>(255 * sqrtf(fminf(1.0f, fmaxf(0.0f, c))) + 0.5f);
}

HD Pixel renderPixel(const Scene& scene, const Camera& cam, int x, int y,
                     int width, int height, int samples) {
    Vec color{};
    uint32_t rays = 0;
    for (int j = 0; j < samples; ++j) {
        for (int i = 0; i < samples; ++i) {
            float u = (2*(x+(i+0.5f)/samples)-width) * cam.scale;
            float v = (height-2*(y+(j+0.5f)/samples)) * cam.scale;
            Vec direction = unit(cam.forward + cam.right*u + cam.up*v);
            ++rays;
            color = color + trace(scene, {cam.eye, direction}, rays);
        }
    }
    color = color * (1.0f / (samples*samples));
    return {{channel(color.x), channel(color.y), channel(color.z), 255}, rays};
}

#ifdef __CUDACC__
__global__ void renderKernel(Scene scene, Camera camera, int w, int h, int ssaa,
                             Pixel* pixels, size_t count) {
    for (size_t i = blockIdx.x*blockDim.x + threadIdx.x; i < count;
         i += gridDim.x*blockDim.x)
        pixels[i] = renderPixel(scene, camera, i%w, i/w, w, h, ssaa);
}

void cudaCheck(cudaError_t status) {
    if (status != cudaSuccess) throw std::runtime_error(cudaGetErrorString(status));
}
#endif

std::vector<Vec> vertices(int body) {
    if (body == 0) return {{1,0,0}, {-1,0,0}, {0,1,0}, {0,-1,0}, {0,0,1}, {0,0,-1}};

    const float golden = (1 + sqrtf(5)) / 2;
    std::vector<Vec> out;
    if (body == 1) {
        for (int x : {-1, 1}) for (int y : {-1, 1}) for (int z : {-1, 1})
            out.push_back({float(x), float(y), float(z)});
    }
    for (int a : {-1, 1}) for (int b : {-1, 1}) {
        float x = body == 1 ? a/golden : float(a), y = b*golden;
        out.push_back({0,x,y});
        out.push_back({y,0,x});
        out.push_back({x,y,0});
    }
    for (Vec& p : out) p = unit(p);
    return out;
}

// Find support planes from vertex triples, merging coplanar triples.
void buildBody(Body& body, int index) {
    auto points = vertices(index);
    int n = static_cast<int>(points.size());
    for (int i = 0; i < n; ++i) for (int j = i+1; j < n; ++j) for (int k = j+1; k < n; ++k) {
        Vec normal = cross(points[j]-points[i], points[k]-points[i]);
        if (dot(normal, normal) < 1e-8f) continue;
        normal = unit(normal);
        float offset = dot(normal, points[i]);
        if (fabsf(offset) < eps) continue;
        if (offset < 0) { normal = normal * -1; offset = -offset; }
        bool face = true;
        for (Vec p : points)
            if (dot(normal, p) > offset+eps) { face = false; break; }
        if (!face) continue;
        for (int f = 0; f < body.count; ++f)
            if (dot(normal, body.planes[f].normal) > 1-eps) { face = false; break; }
        if (!face) continue;
        if (body.count == 20) throw std::runtime_error("too many faces");
        body.planes[body.count++] = {normal, offset * body.radius};
    }
    const int expected[] = {8, 12, 20};
    if (body.count != expected[index]) throw std::runtime_error("invalid solid geometry");

    // Rotate the first face down so that a whole face can rest on the floor.
    Vec z = body.planes[0].normal * -1;
    Vec x = unit(cross(Vec{0,0,1}, z));
    Vec y = cross(z, x);
    float angle = 0.21f + 0.49f*index;
    float c = cosf(angle), s = sinf(angle);
    for (int i = 0; i < body.count; ++i) {
        Vec p = body.planes[i].normal;
        float u = dot(p, x), v = dot(p, y);
        body.planes[i].normal = {c*u-s*v, s*u+c*v, dot(p,z)};
    }
}

struct Motion {
    float r, z, phi, ar, az, wr, wz, wphi, pr, pz;
    Vec at(float t) const {
        float radius = r + ar*sinf(wr*t+pr), angle = phi+wphi*t;
        return {radius*cosf(angle), radius*sinf(angle), z+az*sinf(wz*t+pz)};
    }
};

Camera makeCamera(const Motion& c, const Motion& n, float t, int width, float fov) {
    Vec eye = c.at(t), toward = n.at(t)-eye;
    if (dot(toward, toward) < eps*eps) throw std::runtime_error("camera and target coincide");
    Vec forward = unit(toward);
    Vec right = cross(forward, Vec{0,0,1});
    if (dot(right, right) < eps*eps) right = cross(forward, Vec{0,1,0});
    right = unit(right);
    return {eye, forward, right, cross(right, forward), tanf(fov*pi/360)/width};
}

const char* defaultConfig = R"(144
frames/frame_%d.data
640 360 55
10.1 4.5 -1.57  0.45 1.05  2 2 1  0.3 0.1
0.19 0.76 0   0.07 0.16  2 1 1  0 0.4
-2.12 0.48 0.692820  0.027 0.53 0.64  1.20 0 0 0
0 -1.06 1.064837  0.99 0.31 0.075  1.34 0 0 0
2.04 0.54 0.929745  0.47 0.18 0.89  1.17 0 0 0
-5.4 -5.4 0   5.4 -5.4 0   5.4 5.4 0   -5.4 5.4 0   -  0.17 0.24 0.34  0
1
-3.7 -4.1 7.7  1 0.96 0.89
0 2
)";

Vec readVec() {
    Vec a{};
    if (!(std::cin >> a.x >> a.y >> a.z)) throw std::runtime_error("invalid vector");
    return a;
}

Motion readMotion() {
    Motion m{};
    if (!(std::cin >> m.r >> m.z >> m.phi >> m.ar >> m.az >> m.wr >> m.wz
                   >> m.wphi >> m.pr >> m.pz)) throw std::runtime_error("invalid camera motion");
    return m;
}

void writeFrame(const std::string& path, int w, int h, const std::vector<RGBA>& image) {
    std::ofstream out(path, std::ios::binary);
    const uint32_t dims[] = {static_cast<uint32_t>(w), static_cast<uint32_t>(h)};
    for (uint32_t value : dims) {
        uint8_t bytes[] = {uint8_t(value), uint8_t(value>>8), uint8_t(value>>16), uint8_t(value>>24)};
        out.write(reinterpret_cast<const char*>(bytes), sizeof(bytes));
    }
    out.write(reinterpret_cast<const char*>(image.data()), image.size()*sizeof(RGBA));
    out.close();
    if (!out) throw std::runtime_error("cannot write " + path);
}

void run(bool gpu) {
    int frames, w, h;
    float fov;
    std::string path;
    if (!(std::cin >> frames >> path >> w >> h >> fov) ||
        frames < 1 || w < 1 || h < 1 || !(fov > 0 && fov < 180))
        throw std::runtime_error("invalid frame parameters");
    auto marker = path.find("%d");
    if (marker == std::string::npos || path.find("%d", marker+2) != std::string::npos)
        throw std::runtime_error("output path must contain one %d");
    Motion eye = readMotion(), target = readMotion();

    Scene scene{};
    for (int i = 0; i < 3; ++i) {
        auto& body = scene.bodies[i];
        body.center = readVec();
        body.color = readVec();
        float reflection, transparency;
        int edgeLights;
        if (!(std::cin >> body.radius >> reflection >> transparency >> edgeLights) || body.radius <= 0)
            throw std::runtime_error("invalid solid parameters");
        buildBody(body, i);
    }
    for (Vec& p : scene.floor) p = readVec();
    std::string texture;
    float reflection;
    int lights;
    if (!(std::cin >> texture)) throw std::runtime_error("missing floor texture field");
    scene.floorColor = readVec();
    if (!(std::cin >> reflection >> lights) || lights < 1 || lights > 4)
        throw std::runtime_error("invalid light count");
    for (int i = 0; i < lights; ++i) {
        Vec position = readVec(), color = readVec();
        if (i == 0) { scene.light = position; scene.lightColor = color; }
    }
    int depth, ssaa;
    if (!(std::cin >> depth >> ssaa) || ssaa < 1 ||
        2ULL * ssaa * ssaa > std::numeric_limits<uint32_t>::max())
        throw std::runtime_error("invalid SSAA");
    size_t count = static_cast<size_t>(w)*h;
    std::vector<RGBA> image(count);
    std::vector<Pixel> pixels(gpu ? count : 0);
#ifdef __CUDACC__
    struct DeviceBuffer {
        Pixel* ptr = nullptr;
        ~DeviceBuffer() { if (ptr) cudaFree(ptr); }
    } device;
    if (gpu) cudaCheck(cudaMalloc(reinterpret_cast<void**>(&device.ptr), count*sizeof(Pixel)));
#else
    if (gpu) throw std::runtime_error("GPU mode requires a build with nvcc");
#endif

    for (int f = 0; f < frames; ++f) {
        float t = 2*pi*(float(f)/frames);
        Camera camera = makeCamera(eye, target, t, w, fov);
        uint64_t rays = 0;
        auto start = std::chrono::steady_clock::now();
        if (gpu) {
#ifdef __CUDACC__
            renderKernel<<<256, BLOCK_SIZE>>>(scene, camera, w, h, ssaa, device.ptr, count);
            cudaCheck(cudaGetLastError());
            cudaCheck(cudaMemcpy(pixels.data(), device.ptr, count*sizeof(Pixel), cudaMemcpyDeviceToHost));
            for (size_t i = 0; i < count; ++i) {
                image[i] = pixels[i].rgba;
                rays += pixels[i].rays;
            }
#endif
        } else {
            for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
                Pixel pixel = renderPixel(scene, camera, x, y, w, h, ssaa);
                image[static_cast<size_t>(y)*w+x] = pixel.rgba;
                rays += pixel.rays;
            }
        }
        double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now()-start).count();
        std::string framePath = path;
        framePath.replace(marker, 2, std::to_string(f));
        writeFrame(framePath, w, h, image);
        std::cout << f << '\t' << std::fixed << std::setprecision(3) << ms << '\t' << rays << '\n';
    }
}

int main(int argc, char** argv) {
    try {
        std::string mode = argc == 2 ? argv[1] : "--gpu";
        if (argc > 2 || (mode != "--cpu" && mode != "--gpu" && mode != "--default"))
            throw std::runtime_error("use --cpu, --gpu or --default");
        if (mode == "--default") std::cout << defaultConfig;
        else run(mode == "--gpu");
    } catch (const std::exception& e) {
        std::cerr << "ERROR: " << e.what() << '\n';
    }
    return 0;
}
