local ffi = require("ffi")

ffi.cdef[[
typedef struct GLFWwindow GLFWwindow;
void *objc_autoreleasePoolPush(void);
void objc_autoreleasePoolPop(void *pool);
typedef struct GLFWcursor GLFWcursor;
typedef void (*GLFWframebuffersizefun)(GLFWwindow* window, int width, int height);
typedef void (*GLFWkeyfun)(GLFWwindow* window, int key, int scancode, int action, int mods);
typedef void (*GLFWcharfun)(GLFWwindow* window, unsigned int codepoint);
typedef void (*GLFWcursorposfun)(GLFWwindow* window, double xpos, double ypos);
typedef void (*GLFWmousebuttonfun)(GLFWwindow* window, int button, int action, int mods);
typedef void (*GLFWscrollfun)(GLFWwindow* window, double xoffset, double yoffset);
typedef void (*GLFWwindowfocusfun)(GLFWwindow* window, int focused);
typedef void (*GLFWwindowiconifyfun)(GLFWwindow* window, int iconified);
typedef void (*GLFWwindowcontentscalefun)(GLFWwindow* window, float xscale, float yscale);
typedef void (*GLFWdropfun)(GLFWwindow* window, int path_count, const char* paths[]);
int glfwInit(void);
void glfwInitHint(int hint, int value);
void glfwTerminate(void);
void glfwWindowHint(int hint, int value);
GLFWwindow* glfwCreateWindow(int width, int height, const char* title, void* monitor, GLFWwindow* share);
void glfwDestroyWindow(GLFWwindow* window);
GLFWcursor* glfwCreateStandardCursor(int shape);
void glfwDestroyCursor(GLFWcursor* cursor);
void glfwSetCursor(GLFWwindow* window, GLFWcursor* cursor);
void* glfwGetCocoaWindow(GLFWwindow* window);
void glfwPollEvents(void);
void glfwWaitEventsTimeout(double timeout);
void glfwWaitEvents(void);
int glfwGetWindowAttrib(GLFWwindow* window, int attrib);
int glfwWindowShouldClose(GLFWwindow* window);
void glfwSetWindowShouldClose(GLFWwindow* window, int value);
void glfwSetWindowPos(GLFWwindow* window, int xpos, int ypos);
void glfwSetWindowSize(GLFWwindow* window, int width, int height);
void glfwGetWindowPos(GLFWwindow* window, int* xpos, int* ypos);
void glfwGetWindowSize(GLFWwindow* window, int* width, int* height);
void glfwIconifyWindow(GLFWwindow* window);
void glfwRestoreWindow(GLFWwindow* window);
void glfwGetFramebufferSize(GLFWwindow* window, int* width, int* height);
void glfwGetWindowContentScale(GLFWwindow* window, float* xscale, float* yscale);
void glfwGetCursorPos(GLFWwindow* window, double* xpos, double* ypos);
GLFWframebuffersizefun glfwSetFramebufferSizeCallback(GLFWwindow* window, GLFWframebuffersizefun callback);
GLFWkeyfun glfwSetKeyCallback(GLFWwindow* window, GLFWkeyfun callback);
GLFWcharfun glfwSetCharCallback(GLFWwindow* window, GLFWcharfun callback);
GLFWcursorposfun glfwSetCursorPosCallback(GLFWwindow* window, GLFWcursorposfun callback);
GLFWmousebuttonfun glfwSetMouseButtonCallback(GLFWwindow* window, GLFWmousebuttonfun callback);
GLFWscrollfun glfwSetScrollCallback(GLFWwindow* window, GLFWscrollfun callback);
GLFWwindowfocusfun glfwSetWindowFocusCallback(GLFWwindow* window, GLFWwindowfocusfun callback);
GLFWwindowiconifyfun glfwSetWindowIconifyCallback(GLFWwindow* window, GLFWwindowiconifyfun callback);
GLFWwindowcontentscalefun glfwSetWindowContentScaleCallback(GLFWwindow* window, GLFWwindowcontentscalefun callback);
GLFWdropfun glfwSetDropCallback(GLFWwindow* window, GLFWdropfun callback);
void glfwSetWindowTitle(GLFWwindow* window, const char* title);
void glfwSetClipboardString(GLFWwindow* window, const char* string);
const char* glfwGetClipboardString(GLFWwindow* window);
double glfwGetTime(void);
int glfwGetKeyScancode(int key);
int glfwGetPlatform(void);
int glfwGetError(const char** description);
]]

local ok, glfw = pcall(require("kiwi.ffi.library").load, "glfw", "glfw")
if not ok then
  error("Unable to load GLFW. Run brew install glfw, then make bootstrap: " .. tostring(glfw))
end

return {
  lib = glfw,
  constants = {
    client_api = 0x00022001,
    cocoa_chdir_resources = 0x00051001,
    no_api = 0,
    resizable = 0x00020003,
    transparent_framebuffer = 0x0002000A,
    visible = 0x00020004,
    decorated = 0x00020005,
    focused = 0x00020001,
    scale_framebuffer = 0x0002200D,
    yes = 1,
    no = 0,
    arrow_cursor = 0x00036001,
    ibeam_cursor = 0x00036002,
    crosshair_cursor = 0x00036003,
    pointing_hand_cursor = 0x00036004,
    resize_ew_cursor = 0x00036005,
    resize_ns_cursor = 0x00036006,
    not_allowed_cursor = 0x00036008,
    release = 0,
    press = 1,
    repeat_action = 2,
    mod_shift = 0x0001,
    mod_control = 0x0002,
    mod_alt = 0x0004,
    mod_super = 0x0008,
    key_space = 32,
    key_backslash = 92,
    key_grave = 96,
    key_escape = 256,
    key_enter = 257,
    key_tab = 258,
    key_backspace = 259,
    key_insert = 260,
    key_delete = 261,
    key_right = 262,
    key_left = 263,
    key_down = 264,
    key_up = 265,
    key_page_up = 266,
    key_page_down = 267,
    key_home = 268,
    key_end = 269,
    key_f1 = 290,
    key_f2 = 291,
    key_f3 = 292,
    key_f4 = 293,
    key_f5 = 294,
    key_f6 = 295,
    key_f7 = 296,
    key_f8 = 297,
    key_f9 = 298,
    key_f10 = 299,
    key_f11 = 300,
    key_f12 = 301,
    key_left_super = 343,
    key_right_super = 347,
    key_kp_0 = 320,
    key_kp_1 = 321,
    key_kp_2 = 322,
    key_kp_3 = 323,
    key_kp_4 = 324,
    key_kp_5 = 325,
    key_kp_6 = 326,
    key_kp_7 = 327,
    key_kp_8 = 328,
    key_kp_9 = 329,
    key_kp_decimal = 330,
    key_kp_divide = 331,
    key_kp_multiply = 332,
    key_kp_subtract = 333,
    key_kp_add = 334,
    key_kp_enter = 335,
    key_kp_equal = 336,
  },
}
