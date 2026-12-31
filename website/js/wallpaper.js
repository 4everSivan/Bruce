// 壁纸「竹影」：窗光斜照在纸墙上，竹叶的影子缓缓摇动；深色外观下换成月光。
// 由 WebGL 着色器实时绘制，配色只用站点的纸、墨、绿。WebGL 不可用时露出纸色底。

import { clamp } from "./motion.js";

const VERTEX = `#version 300 es
void main() {
  vec2 p = vec2(gl_VertexID & 1, gl_VertexID >> 1) * 4. - 1.;
  gl_Position = vec4(p, 0., 1.);
}`;

const FRAGMENT = `#version 300 es
precision highp float;
uniform vec2 size;
uniform float time, night, shift;
uniform sampler2D leaf;
out vec4 color;

const vec3 WARM = vec3(.988, .972, .932);
const vec3 NIGHT = vec3(.055, .062, .050);

float hash(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}
float noise(vec2 p) {
  vec2 i = floor(p), f = fract(p);
  f = f * f * f * (f * (f * 6. - 15.) + 10.);
  return mix(
    mix(hash(i), hash(i + vec2(1, 0)), f.x),
    mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}

/* 三格窗光，沿光线方向错切，越往右越虚 */
float windowLight(vec2 uv, vec2 p) {
  vec2 q = vec2(p.x + p.y * .52 + shift * .10, p.y - p.x * .12);
  float soft = .05 + .05 * uv.x, light = 0.;
  for (int i = 0; i < 3; i++) {
    float left = .10 + float(i) * .60;
    light += smoothstep(left - soft, left + soft, q.x) * (1. - smoothstep(left + .53 - soft, left + .53 + soft, q.x));
  }
  light *= 1. - smoothstep(.016 + soft * .5, .0, abs(q.y - .34)) * .55;
  return light * smoothstep(-.42, -.10, q.y) * (1. - smoothstep(.62, 1.02, q.y));
}

/* 三层竹叶远近虚实不同，各自摇动；离枝头越远摆得越大 */
float leafShade(vec2 p) {
  float gust = .5 + .5 * sin(time * .23) * sin(time * .11 + 1.);
  float sway = (noise(vec2(time * .42, 1.)) - .5) * (.5 + gust);
  float shade = 0.;
  for (int k = 0; k < 3; k++) {
    float layer = float(k);
    vec2 g = vec2(p.x / 1.9 + shift * (.03 + .03 * layer), p.y / .95);
    float hang = length(g - vec2(1., -.1));
    vec2 flutter = vec2(noise(g * 5. + time * .55 + layer * 9.), noise(g * 5. - time * .5 + layer * 5.)) - .5;
    g += vec2(sway * (.030 + .016 * layer), sway * .014) * hang + .0045 * flutter * (1. + gust * 2.);
    vec4 s = texture(leaf, g);
    float mask = k == 0 ? s.r * .42 : k == 1 ? s.g * .62 : s.b * .80;
    shade = 1. - (1. - shade) * (1. - mask);
  }
  return shade;
}

void main() {
  vec2 uv = vec2(gl_FragCoord.x, size.y - gl_FragCoord.y) / size;
  vec2 p = vec2(uv.x * size.x / size.y, uv.y);
  float window = windowLight(uv, p), shade = leafShade(p);
  float light = window * (1. - shade), ambient = .22 * (1. - shade * .55);
  float glow = .5 + .5 * noise(p * 1.3 + 4.);

  vec3 wall = mix(vec3(.836, .846, .782), vec3(.888, .882, .828), uv.x * .5 + glow * .4);
  vec3 day = mix(wall, WARM, clamp(light * .92 + ambient * .5, 0., 1.));
  day = mix(day, day * vec3(.90, .945, .885), window * shade * .95);
  vec3 dark = mix(NIGHT, vec3(.150, .205, .152), clamp(light * .85 + ambient * .3, 0., 1.));

  /* 纸面颗粒，同时消除色带 */
  float grain = (hash(gl_FragCoord.xy) - .5) * mix(.016, .010, night);
  color = vec4(mix(day, dark, night) + grain, 1.);
}`;

// ---------------------------------------------------------------- 竹叶贴图
const TEXTURE = { width: 1536, height: 768 };
/** 远、中、近三层，虚化程度不同，分别存进 r、g、b 通道。 */
const LAYERS = [
  { blur: 17, size: 178, stems: 5 },
  { blur: 7, size: 142, stems: 5 },
  { blur: 2.4, size: 112, stems: 4 },
];

/** 固定种子，每次打开都是同一丛竹子。 */
const seeded = (seed) => (low = 0, high = 1) => {
  seed = (seed * 16807) % 2147483647;
  return low + (high - low) * (seed / 2147483647);
};

const drawBlade = (g, random, x, y, angle, length) => {
  const width = length * random(0.062, 0.085);
  g.save();
  g.translate(x, y);
  g.rotate(angle);
  g.beginPath();
  g.moveTo(0, 0);
  g.bezierCurveTo(length * 0.16, -width * 1.25, length * 0.55, -width, length, length * 0.03);
  g.bezierCurveTo(length * 0.55, width * 0.9, length * 0.16, width * 1.15, 0, 0);
  g.fill();
  g.restore();
};

/** 一根细枝，每节带两片叶，末端散开四片。 */
const drawTwig = (g, random, size, x, y, angle, length) => {
  const joints = 4 + Math.floor(random(0, 3));
  g.lineWidth = size * 0.014;
  for (let i = 0; i < joints; i += 1) {
    angle += random(-0.05, 0.13);
    const nextX = x + (Math.cos(angle) * length) / joints;
    const nextY = y + (Math.sin(angle) * length) / joints;
    g.beginPath();
    g.moveTo(x, y);
    g.lineTo(nextX, nextY);
    g.stroke();
    [x, y] = [nextX, nextY];
    const fan = i === joints - 1 ? [-0.5, -0.12, 0.26, 0.66] : [random(0.3, 0.6), random(0.75, 1.15)];
    for (const spread of fan) drawBlade(g, random, x, y, angle + spread + random(-0.1, 0.1), size * random(0.72, 1.12));
  }
};

/** 沿一个方向做一次滑动平均；stride 与 step 分别是行内与行间的下标间隔。 */
const boxBlur = (values, radius, count, stride, lines, step) => {
  const line = new Float32Array(count);
  const size = radius * 2 + 1;
  for (let n = 0; n < lines; n += 1) {
    const base = n * step;
    for (let i = 0; i < count; i += 1) line[i] = values[base + i * stride];
    let sum = 0;
    for (let i = 0; i <= radius; i += 1) sum += line[i];
    for (let i = 0; i < count; i += 1) {
      values[base + i * stride] = sum / size;
      sum += (line[i + radius + 1] ?? 0) - (line[i - radius] ?? 0);
    }
  }
};
/** 三次滑动平均近似高斯模糊。Safari 不支持画布的 filter，因此自行计算，各浏览器画面一致。 */
const blurAlpha = (alpha, width, height, sigma) => {
  const passes = 3;
  const ideal = Math.sqrt((12 * sigma ** 2) / passes + 1);
  const small = Math.floor((ideal - 1) / 2);
  const split = Math.round((passes * (ideal ** 2 - (2 * small + 3) ** 2)) / ((2 * small + 1) ** 2 - (2 * small + 3) ** 2));
  for (let pass = 0; pass < passes; pass += 1) {
    const radius = pass < split ? small : small + 1;
    boxBlur(alpha, radius, width, 1, height, width);
    boxBlur(alpha, radius, height, width, width, 1);
  }
};

const drawLeaves = () => {
  const { width, height } = TEXTURE;
  const pixels = new Uint8ClampedArray(width * height * 4);
  const random = seeded(11);
  LAYERS.forEach(({ blur, size, stems }, layer) => {
    const art = new OffscreenCanvas(width, height);
    const g = art.getContext("2d", { willReadFrequently: true });
    // 枝条从右上方垂进来，左下角另有几片
    for (let i = 0; i < stems; i += 1) {
      const x = width * (0.5 + (0.52 * (i + random(0.1, 0.9))) / stems);
      const y = random(-90, 40) + layer * 14;
      for (let k = 0; k < 3; k += 1) drawTwig(g, random, size, x + random(-60, 60), y + k * random(50, 120), Math.PI * random(0.5, 0.86), size * random(1.9, 3.1));
    }
    for (let k = 0; k < 2 + layer; k += 1) drawTwig(g, random, size, random(-60, 40), height * random(0.8, 1.02), -random(0.12, 0.62), size * random(1.3, 2.1));

    const drawn = g.getImageData(0, 0, width, height).data;
    const alpha = new Float32Array(width * height);
    for (let i = 0; i < alpha.length; i += 1) alpha[i] = drawn[i * 4 + 3];
    blurAlpha(alpha, width, height, blur);
    for (let i = 0; i < alpha.length; i += 1) pixels[i * 4 + layer] = alpha[i];
  });
  for (let i = 3; i < pixels.length; i += 4) pixels[i] = 255;
  return new ImageData(pixels, width, height);
};

// ---------------------------------------------------------------- 渲染
const compile = (gl) => {
  const program = gl.createProgram();
  for (const [type, source] of [[gl.VERTEX_SHADER, VERTEX], [gl.FRAGMENT_SHADER, FRAGMENT]]) {
    const shader = gl.createShader(type);
    gl.shaderSource(shader, source);
    gl.compileShader(shader);
    if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) throw new Error(`壁纸着色器编译失败: ${gl.getShaderInfoLog(shader)}`);
    gl.attachShader(program, shader);
  }
  gl.linkProgram(program);
  gl.useProgram(program);
  gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
  gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, drawLeaves());
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
  return (name) => gl.getUniformLocation(program, name);
};

/** 画面本就柔和，低分辨率即可。 */
const RESOLUTION = 0.75;
const state = { night: 0, shift: 0 };
const goal = { night: 0, shift: 0 };

export const setNight = (on, { immediate = false } = {}) => {
  goal.night = Number(on);
  if (immediate) state.night = goal.night;
};
/** 随章节横移窗光与竹影；position 为 0 到 1 的页面进度。 */
export const drift = (position) => (goal.shift = position);

export const startWallpaper = () => {
  const canvas = document.getElementById("wallpaper");
  const gl = canvas.getContext("webgl2", { antialias: false, alpha: false, powerPreference: "low-power" });
  if (!gl) return;
  const locate = compile(gl);
  const uniforms = { size: locate("size"), time: locate("time"), night: locate("night"), shift: locate("shift") };
  let last = 0;

  const paint = (now) => {
    requestAnimationFrame(paint);
    // 平时 30 帧，翻章时满帧
    const moving = Math.abs(goal.night - state.night) > 0.002 || Math.abs(goal.shift - state.shift) > 0.0004;
    if (now - last < (moving ? 15 : 32)) return;
    const elapsed = Math.min(0.1, (now - last) / 1000);
    last = now;
    state.night += clamp(goal.night - state.night, -elapsed / 0.8, elapsed / 0.8);
    state.shift += (goal.shift - state.shift) * (1 - Math.exp(-elapsed * 3.2));
    const width = Math.round(innerWidth * RESOLUTION);
    const height = Math.round(innerHeight * RESOLUTION);
    if (canvas.width !== width || canvas.height !== height) {
      canvas.width = width;
      canvas.height = height;
      gl.viewport(0, 0, width, height);
    }
    gl.uniform2f(uniforms.size, width, height);
    gl.uniform1f(uniforms.time, now / 1000 + 40);
    gl.uniform1f(uniforms.night, state.night);
    gl.uniform1f(uniforms.shift, state.shift);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  };
  requestAnimationFrame(paint);
};
