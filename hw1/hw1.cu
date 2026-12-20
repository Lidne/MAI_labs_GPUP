#include <cmath>
#include <cstdio>

int main() {
    float a, b, c;
    if (std::scanf("%f %f %f", &a, &b, &c) != 3) {
        std::fprintf(stderr, "ERROR: expected three coefficients\n");
        return 0;
    }

    if (a == 0.0f) {
        if (b != 0.0f) {
            std::printf("%.6f\n", c == 0.0f ? 0.0f : -c / b);
        } else if (c == 0.0f) {
            std::puts("any");
        } else {
            std::puts("incorrect");
        }
        return 0;
    }

    const float d = b * b - 4.0f * a * c;
    if (d < 0.0f) {
        std::puts("imaginary");
    } else if (d == 0.0f) {
        std::printf("%.6f\n", b == 0.0f ? 0.0f : -b / (2.0f * a));
    } else {
        // Use the numerator with matching signs to avoid cancellation.
        const float q = -0.5f * (b + std::copysign(std::sqrt(d), b));
        const float root = q / a;
        const float other = c == 0.0f ? 0.0f : c / q;
        if (std::signbit(b)) {
            std::printf("%.6f %.6f\n", root, other);
        } else {
            std::printf("%.6f %.6f\n", other, root);
        }
    }
}
