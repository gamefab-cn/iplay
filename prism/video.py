from pathlib import Path
from tempfile import TemporaryDirectory

from PySide6.QtCore import Qt, Signal
from PySide6.QtGui import QColor, QFont, QOpenGLContext, QPainter
from PySide6.QtOpenGLWidgets import QOpenGLWidget

import mpv


ARTCNN = Path(__file__).with_name("shaders") / "ArtCNN_C4F16.glsl"


class Video(QOpenGLWidget):
    redraw = Signal()
    render_error = Signal(str)
    split_changed = Signal(float)

    def __init__(self, player):
        super().__init__()
        self.setMinimumSize(400, 250)
        self.player = player
        self.renderer = None
        self.caption = ""
        self.compare = False
        self.split = 0.5
        self.dragging = False
        self.aspect = 0.0
        self.shader_dir = TemporaryDirectory(prefix="prism-shader-")
        self.shader_slot = 0
        self.redraw.connect(self.update, Qt.ConnectionType.QueuedConnection)
        self.get_proc = mpv.MpvGlGetProcAddressFn(self.gl_proc)

    @staticmethod
    def gl_proc(_, name):
        context = QOpenGLContext.currentContext()
        address = context.getProcAddress(name.decode("ascii"))
        return int(address) if address else None

    def initializeGL(self):
        try:
            self.renderer = mpv.MpvRenderContext(
                self.player, "opengl", opengl_init_params={"get_proc_address": self.get_proc}
            )
            self.renderer.update_cb = self.redraw.emit
            self.context().aboutToBeDestroyed.connect(self.release_gl)
        except (RuntimeError, ValueError, OSError) as error:
            self.render_error.emit(f"无法初始化 OpenGL 视频输出：{error}")

    def paintGL(self):
        if self.renderer:
            ratio = self.devicePixelRatioF()
            self.renderer.render(
                opengl_fbo={"fbo": self.defaultFramebufferObject(),
                            "w": round(self.width() * ratio), "h": round(self.height() * ratio)},
                flip_y=True,
            )
        painter = QPainter(self)
        if not self.renderer:
            painter.fillRect(self.rect(), QColor("#080a0d"))
        if self.compare:
            left, width = self.video_width()
            x = round(left + width * self.split)
            painter.setPen(QColor("#dafa78"))
            painter.drawLine(x, 0, x, self.height())
            painter.drawText(16, 32, "原画")
            painter.drawText(self.width() - 100, 32, "画质增强")
        if self.caption:
            painter.setFont(QFont(self.font().family(), 17, QFont.Weight.DemiBold))
            bounds = self.rect().adjusted(28, 0, -28, -32)
            flags = Qt.AlignmentFlag.AlignHCenter | Qt.AlignmentFlag.AlignBottom | Qt.TextFlag.TextWordWrap
            text_rect = painter.boundingRect(bounds, flags, self.caption)
            painter.fillRect(text_rect.adjusted(-12, -6, 12, 6), QColor(0, 0, 0, 209))
            painter.setPen(QColor("#ffffff"))
            painter.drawText(bounds, flags, self.caption)
        painter.end()

    def mousePressEvent(self, event):
        if self.compare and event.button() == Qt.MouseButton.LeftButton:
            self.dragging = True
            self.move_split(event.position().x())

    def mouseMoveEvent(self, event):
        if self.dragging:
            self.move_split(event.position().x())

    def mouseReleaseEvent(self, event):
        if self.dragging:
            self.dragging = False
            self.move_split(event.position().x())
            self.split_changed.emit(self.split)

    def move_split(self, x):
        left, width = self.video_width()
        self.split = max(0.08, min(0.92, (x - left) / max(1, width)))
        self.update()

    def video_width(self):
        width = min(self.width(), self.height() * self.aspect) if self.aspect else self.width()
        return (self.width() - width) / 2, width

    def set_enhancement(self, enabled, compare, neural_shader):
        shader = None
        if enabled:
            if neural_shader and not compare:
                shader = neural_shader
            else:
                if neural_shader == ARTCNN:
                    # Compare against the input luma using the same frame and sampler.
                    code = ARTCNN.read_text(encoding="utf-8")
                    code = code.replace("//!BIND conv2d_6\n", "//!BIND conv2d_6\n//!BIND LUMA\n")
                    code = code.replace("    imageStore(out_image, ivec2(gl_GlobalInvocationID),",
                                        f"    if (LUMA_pos.x < {self.split:.6f})\n"
                                        "        result.x = LUMA_tex(LUMA_pos).x;\n"
                                        "    imageStore(out_image, ivec2(gl_GlobalInvocationID),")
                    # Also show a detail-enhanced side when the model's upscale condition skips it.
                    code += "\n" + SHARPEN.replace("SPLIT", f"{self.split:.6f}")
                else:
                    code = SHARPEN.replace("SPLIT", f"{self.split if compare else 0:.6f}")
                self.shader_slot += 1
                shader = Path(self.shader_dir.name) / f"prism-{self.shader_slot}.glsl"
                shader.write_text(code, encoding="utf-8")
        self.player.command("change-list", "glsl-shaders", "clr", "")
        self.player.scale = "ewa_lanczossharp" if enabled and not compare else "bilinear"
        if shader:
            self.player.command("change-list", "glsl-shaders", "append", str(shader))
        for old_shader in Path(self.shader_dir.name).glob("prism-*.glsl"):
            if old_shader != shader:
                old_shader.unlink(missing_ok=True)
        self.compare = enabled and compare
        self.update()

    def release_gl(self):
        if self.renderer:
            self.makeCurrent()
            self.renderer.free()
            self.renderer = None
            self.doneCurrent()

    def shutdown(self):
        self.release_gl()
        self.shader_dir.cleanup()


SHARPEN = """//!HOOK SCALED
//!BIND HOOKED
//!DESC Prism adaptive detail
vec4 hook() {
    vec4 center = HOOKED_tex(HOOKED_pos);
    if (HOOKED_pos.x < SPLIT)
        return center;
    vec3 near_mean = 0.25 * (
        HOOKED_texOff(vec2(1, 0)).rgb + HOOKED_texOff(vec2(-1, 0)).rgb +
        HOOKED_texOff(vec2(0, 1)).rgb + HOOKED_texOff(vec2(0, -1)).rgb);
    vec3 detail = center.rgb - near_mean;
    float contrast = max(max(abs(detail.r), abs(detail.g)), abs(detail.b));
    float gain = 0.65 * smoothstep(0.008, 0.035, contrast) *
        (1.0 - 0.5 * smoothstep(0.14, 0.38, contrast));
    return vec4(center.rgb + clamp(detail * gain, vec3(-0.08), vec3(0.08)), center.a);
}
"""
