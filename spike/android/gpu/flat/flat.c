// Draws flat-shaded primitives whose vertices each carry their own colour, reads the pixels back and compares them
// with GLES's rule: a flat varying takes the last vertex of each triangle (GLES 3.0, 2.14.8 and table 2.12).
// Prints the GLES driver it got, each sample seen against the one expected, and which vertex each one came from.
// Exits 1 when any sample is not the last vertex's colour. With an argument, waits that many seconds after drawing
// with the context alive, so the host's Metal regions can be read while the process holds its Vulkan device. A second
// argument, 0 to 3, draws only that primitive, to see which draws make KosmicKrisp unroll.
#include <EGL/egl.h>
#include <GLES3/gl3.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define SIZE 64

static const char *vertex_source =
    "#version 300 es\n"
    "in vec2 position;\n"
    "in vec4 colour;\n"
    "flat out vec4 picked;\n"
    "void main() { gl_Position = vec4(position, 0.0, 1.0); picked = colour; }\n";

static const char *fragment_source =
    "#version 300 es\n"
    "precision mediump float;\n"
    "flat in vec4 picked;\n"
    "out vec4 result;\n"
    "void main() { result = picked; }\n";

static const char *colour_names[] = {"red", "green", "blue", "yellow"};
static const GLfloat colours[4][4] = {{1, 0, 0, 1}, {0, 1, 0, 1}, {0, 0, 1, 1}, {1, 1, 0, 1}};

// One draw in its own quarter of the framebuffer, with up to two sample points (in that quarter's clip space) and the
// vertex each one must take under GLES's last-vertex rule and under the first-vertex rule (Vulkan's and Metal's).
struct draw {
    const char *name;
    GLenum mode;
    int indexed;
    GLfloat positions[4][2];
    GLubyte indices[3];
    int count;
    int samples;
    GLfloat at[2][2];
    int last[2];
    int first[2];
};

static const struct draw draws[] = {
    {"triangles", GL_TRIANGLES, 0, {{-1, -1}, {3, -1}, {-1, 3}}, {0}, 3, 1, {{0, 0}}, {2}, {0}},
    {"triangles, indexed 2 0 1", GL_TRIANGLES, 1, {{-1, -1}, {3, -1}, {-1, 3}}, {2, 0, 1}, 3, 1, {{0, 0}}, {1}, {2}},
    // Triangle 0 is vertices 0 1 2 (below the diagonal), triangle 1 is 1 2 3 (above it).
    {"triangle strip", GL_TRIANGLE_STRIP, 0, {{-1, -1}, {-1, 1}, {1, -1}, {1, 1}}, {0}, 4, 2,
     {{-0.5f, -0.5f}, {0.5f, 0.5f}}, {2, 3}, {0, 1}},
    // Triangle 0 is vertices 0 1 2 (below the diagonal), triangle 1 is 0 2 3 (above it); GL's first vertex of a fan
    // triangle is i + 1, not the hub.
    {"triangle fan", GL_TRIANGLE_FAN, 0, {{-1, -1}, {1, -1}, {1, 1}, {-1, 1}}, {0}, 4, 2,
     {{0.5f, -0.5f}, {-0.5f, 0.5f}}, {2, 3}, {1, 2}},
};

static GLuint compile(GLenum type, const char *source) {
    GLuint shader = glCreateShader(type);
    glShaderSource(shader, 1, &source, NULL);
    glCompileShader(shader);
    GLint ok;
    glGetShaderiv(shader, GL_COMPILE_STATUS, &ok);
    if (!ok) {
        char log[1024];
        glGetShaderInfoLog(shader, sizeof log, NULL, log);
        fprintf(stderr, "shader: %s\n", log);
        exit(2);
    }
    return shader;
}

static int same(const GLubyte *pixel, const GLfloat *colour) {
    for (int c = 0; c < 4; c++)
        if (abs(pixel[c] - (int)(colour[c] * 255)) > 2) return 0;
    return 1;
}

static void print_loaded_driver(void) {
    FILE *maps = fopen("/proc/self/maps", "r");
    char line[512], last[512] = "";
    while (maps && fgets(line, sizeof line, maps)) {
        char *path = strchr(line, '/');
        if (!path || !(strstr(path, "/egl/") || strstr(path, "vulkan") || strstr(path, "GLES"))) continue;
        if (strcmp(path, last) == 0) continue;
        strcpy(last, path);
        printf("loaded %s", path);
    }
    if (maps) fclose(maps);
}

int main(int argc, char **argv) {
    EGLDisplay display = eglGetDisplay(EGL_DEFAULT_DISPLAY);
    if (!eglInitialize(display, NULL, NULL)) return fprintf(stderr, "eglInitialize failed\n"), 2;
    const EGLint config_attributes[] = {EGL_SURFACE_TYPE, EGL_PBUFFER_BIT, EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT,
                                        EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8,
                                        EGL_NONE};
    EGLConfig config;
    EGLint configs;
    if (!eglChooseConfig(display, config_attributes, &config, 1, &configs) || configs < 1)
        return fprintf(stderr, "no RGBA8 pbuffer config for GLES 3\n"), 2;
    const EGLint surface_attributes[] = {EGL_WIDTH, SIZE, EGL_HEIGHT, SIZE, EGL_NONE};
    EGLSurface surface = eglCreatePbufferSurface(display, config, surface_attributes);
    const EGLint context_attributes[] = {EGL_CONTEXT_CLIENT_VERSION, 3, EGL_NONE};
    EGLContext context = eglCreateContext(display, config, EGL_NO_CONTEXT, context_attributes);
    if (surface == EGL_NO_SURFACE || context == EGL_NO_CONTEXT || !eglMakeCurrent(display, surface, surface, context))
        return fprintf(stderr, "no GLES 3 context: 0x%x\n", eglGetError()), 2;

    printf("EGL_VENDOR %s\nGL_RENDERER %s\nGL_VERSION %s\n", eglQueryString(display, EGL_VENDOR),
           glGetString(GL_RENDERER), glGetString(GL_VERSION));
    printf("GL_ANGLE_provoking_vertex %s\n",
           strstr((const char *)glGetString(GL_EXTENSIONS), "GL_ANGLE_provoking_vertex") ? "exposed" : "absent");
    print_loaded_driver();

    GLuint program = glCreateProgram();
    glAttachShader(program, compile(GL_VERTEX_SHADER, vertex_source));
    glAttachShader(program, compile(GL_FRAGMENT_SHADER, fragment_source));
    glBindAttribLocation(program, 0, "position");
    glBindAttribLocation(program, 1, "colour");
    glLinkProgram(program);
    glUseProgram(program);
    glEnableVertexAttribArray(0);
    glEnableVertexAttribArray(1);

    glClearColor(0, 0, 0, 1);
    glClear(GL_COLOR_BUFFER_BIT);
    int quarters = sizeof draws / sizeof draws[0], failures = 0, samples = 0, only = argc > 2 ? atoi(argv[2]) : -1;
    for (int d = 0; d < quarters; d++) {
        if (only >= 0 && d != only) continue;
        glViewport((d % 2) * SIZE / 2, (d / 2) * SIZE / 2, SIZE / 2, SIZE / 2);
        glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, draws[d].positions);
        glVertexAttribPointer(1, 4, GL_FLOAT, GL_FALSE, 0, colours);
        if (draws[d].indexed)
            glDrawElements(draws[d].mode, draws[d].count, GL_UNSIGNED_BYTE, draws[d].indices);
        else
            glDrawArrays(draws[d].mode, 0, draws[d].count);
    }
    GLubyte pixels[SIZE * SIZE * 4];
    glReadPixels(0, 0, SIZE, SIZE, GL_RGBA, GL_UNSIGNED_BYTE, pixels);
    if (glGetError() != GL_NO_ERROR) return fprintf(stderr, "GL error after drawing\n"), 2;

    for (int d = 0; d < quarters; d++) {
        if (only >= 0 && d != only) continue;
        for (int s = 0; s < draws[d].samples; s++) {
            int x = (d % 2) * SIZE / 2 + (int)((draws[d].at[s][0] + 1) * SIZE / 4);
            int y = (d / 2) * SIZE / 2 + (int)((draws[d].at[s][1] + 1) * SIZE / 4);
            const GLubyte *seen = pixels + (y * SIZE + x) * 4;
            int last = draws[d].last[s], first = draws[d].first[s];
            const char *from = same(seen, colours[last]) ? "last vertex" : same(seen, colours[first]) ? "first vertex"
                                                                                                    : "neither";
            samples++;
            if (!same(seen, colours[last])) failures++;
            printf("%-26s triangle %d at %2d,%2d: seen %3d %3d %3d %3d, GLES wants %3.0f %3.0f %3.0f %3.0f (%s): %s, %s\n",
                   draws[d].name, s, x, y, seen[0], seen[1], seen[2], seen[3], colours[last][0] * 255,
                   colours[last][1] * 255, colours[last][2] * 255, colours[last][3] * 255, colour_names[last], from,
                   same(seen, colours[last]) ? "PASS" : "FAIL");
        }
    }
    printf("%s: %d of %d samples wrong\n", failures ? "FAIL" : "PASS", failures, samples);
    fflush(stdout);
    if (argc > 1) sleep(atoi(argv[1]));
    eglTerminate(display);
    return failures ? 1 : 0;
}
