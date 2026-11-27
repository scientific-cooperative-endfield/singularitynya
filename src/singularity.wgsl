// Singularity Duel -> Intentional Panic
// Single-pass procedural 3D raymarching + gravitational lensing + relativistic duel + GPU meltdown.
// Designed for 2 GB VRAM / older Vulkan GPUs: zero textures, zero vertex buffers, fullscreen triangle.

struct Uniforms {
    time: f32,
    width: f32,
    height: f32,
    collapse_boost: f32,
}

@group(0) @binding(0)
var<uniform> u: Uniforms;

struct VertexOut {
    @builtin(position) pos: vec4<f32>,
    @location(0) uv: vec2<f32>,
}

@vertex
fn vs_main(@builtin(vertex_index) vid: u32) -> VertexOut {
    // Fullscreen triangle covering NDC [-1, 1] x [-1, 1]
    var positions = array<vec2<f32>, 3>(
        vec2<f32>(-1.0, -3.0),
        vec2<f32>(-1.0,  1.0),
        vec2<f32>( 3.0,  1.0),
    );
    let p = positions[vid];
    var out: VertexOut;
    out.pos = vec4<f32>(p, 0.0, 1.0);
    out.uv = p * 0.5 + vec2<f32>(0.5, 0.5);
    return out;
}

const PI: f32 = 3.14159265359;
const TAU: f32 = 6.28318530718;

// -----------------------------------------------------------------------------
// Fast procedural hashes & noise (zero texture fetches)
// -----------------------------------------------------------------------------

fn hash11(p_in: f32) -> f32 {
    var p = fract(p_in * 0.1031);
    p = p * (p + 33.33);
    p = p * (p + p);
    return fract(p);
}

fn hash21(p_in: vec2<f32>) -> f32 {
    var p3 = fract(vec3<f32>(p_in.x, p_in.y, p_in.x) * 0.1031);
    p3 = p3 + vec3<f32>(dot(p3, vec3<f32>(p3.y, p3.z, p3.x) + vec3<f32>(33.33)));
    return fract((p3.x + p3.y) * p3.z);
}

fn hash31(p_in: vec3<f32>) -> f32 {
    var p3 = fract(p_in * 0.1031);
    p3 = p3 + vec3<f32>(dot(p3, p3.zyx + vec3<f32>(31.32)));
    return fract((p3.x + p3.y) * p3.z);
}

fn noise2(p: vec2<f32>) -> f32 {
    let i = floor(p);
    let f = fract(p);
    let u2 = f * f * (vec2<f32>(3.0) - 2.0 * f);
    let a = hash21(i);
    let b = hash21(i + vec2<f32>(1.0, 0.0));
    let c = hash21(i + vec2<f32>(0.0, 1.0));
    let d = hash21(i + vec2<f32>(1.0, 1.0));
    return mix(mix(a, b, u2.x), mix(c, d, u2.x), u2.y);
}

fn noise3(p: vec3<f32>) -> f32 {
    let i = floor(p);
    let f = fract(p);
    let u3 = f * f * (vec3<f32>(3.0) - 2.0 * f);

    let n000 = hash31(i + vec3<f32>(0.0, 0.0, 0.0));
    let n100 = hash31(i + vec3<f32>(1.0, 0.0, 0.0));
    let n010 = hash31(i + vec3<f32>(0.0, 1.0, 0.0));
    let n110 = hash31(i + vec3<f32>(1.0, 1.0, 0.0));
    let n001 = hash31(i + vec3<f32>(0.0, 0.0, 1.0));
    let n101 = hash31(i + vec3<f32>(1.0, 0.0, 1.0));
    let n011 = hash31(i + vec3<f32>(0.0, 1.0, 1.0));
    let n111 = hash31(i + vec3<f32>(1.0, 1.0, 1.0));

    let nx00 = mix(n000, n100, u3.x);
    let nx10 = mix(n010, n110, u3.x);
    let nx01 = mix(n001, n101, u3.x);
    let nx11 = mix(n011, n111, u3.x);

    let nxy0 = mix(nx00, nx10, u3.y);
    let nxy1 = mix(nx01, nx11, u3.y);
    return mix(nxy0, nxy1, u3.z);
}

fn fbm2(p_in: vec2<f32>) -> f32 {
    var p = p_in;
    var v = 0.0;
    var a = 0.5;
    let rot = mat2x2<f32>(0.8, 0.6, -0.6, 0.8);
    for (var i = 0; i < 4; i = i + 1) {
        v = v + a * noise2(p);
        p = rot * p * 2.03 + vec2<f32>(17.1, 31.7);
        a = a * 0.5;
    }
    return v;
}

fn rot2(a: f32) -> mat2x2<f32> {
    let c = cos(a);
    let s = sin(a);
    return mat2x2<f32>(c, -s, s, c);
}

// Distance from point p to line segment a-b, returning (distance, segment_t)
fn dist_segment(p: vec3<f32>, a: vec3<f32>, b: vec3<f32>) -> vec2<f32> {
    let pa = p - a;
    let ba = b - a;
    let denom = max(dot(ba, ba), 1e-5);
    let h = clamp(dot(pa, ba) / denom, 0.0, 1.0);
    return vec2<f32>(length(pa - ba * h), h);
}

// -----------------------------------------------------------------------------
// Procedural starfield + deep-space nebula (lenses naturally with bent ray dir)
// -----------------------------------------------------------------------------

fn sample_cosmos(dir: vec3<f32>, t: f32, chaos: f32) -> vec3<f32> {
    let d = normalize(dir);
    var col = vec3<f32>(0.008, 0.010, 0.022);

    // Galactic band & cosmic dust
    let band = exp(-abs(d.y * 2.6 + d.x * 0.55) * 2.4);
    let n1 = noise3(d * 3.2 + vec3<f32>(0.0, t * 0.03, 0.0));
    let n2 = noise3(d * 7.5 - vec3<f32>(t * 0.04, 0.0, 1.7));
    let neb = pow(clamp(n1 * 0.65 + n2 * 0.35, 0.0, 1.0), 2.2) * band;

    let neb_col_a = vec3<f32>(0.10, 0.22, 0.52);
    let neb_col_b = vec3<f32>(0.48, 0.14, 0.38);
    col = col + mix(neb_col_a, neb_col_b, n2) * neb * (0.95 + chaos * 0.8);

    // Two layers of crisp procedural 3D stars (cubed grid cells on sphere)
    for (var layer = 0; layer < 2; layer = layer + 1) {
        let scale = select(58.0, 115.0, layer == 1);
        let p = d * scale;
        let cell = floor(p);
        let f = fract(p) - vec3<f32>(0.5);
        let rnd = hash31(cell + vec3<f32>(f32(layer) * 91.7));
        if (rnd > 0.968) {
            let jitter = vec3<f32>(
                hash31(cell + vec3<f32>(1.1, 2.3, 3.7)),
                hash31(cell + vec3<f32>(4.9, 5.2, 6.4)),
                hash31(cell + vec3<f32>(7.8, 8.1, 9.5))
            ) - vec3<f32>(0.5);
            let dist = length(f - jitter * 0.55);
            let twinkle = 0.75 + 0.25 * sin(t * (3.0 + rnd * 9.0) + rnd * 60.0);
            let star = exp(-dist * dist * select(42.0, 68.0, layer == 1)) * twinkle;
            let temp = hash31(cell + vec3<f32>(13.3, 7.1, 2.9));
            let star_col = mix(
                vec3<f32>(1.0, 0.72, 0.52),
                vec3<f32>(0.68, 0.86, 1.0),
                temp
            );
            col = col + star_col * star * select(2.1, 1.4, layer == 1);
        }
    }

    return col;
}

// -----------------------------------------------------------------------------
// Accretion disk volumetric glow around a single black hole
// -----------------------------------------------------------------------------

fn eval_disk(
    rel_pos: vec3<f32>,
    bh_r: f32,
    t: f32,
    tilt_x: f32,
    tilt_z: f32,
    base_hot: vec3<f32>,
    base_cool: vec3<f32>,
    spin_dir: f32,
    intensity: f32,
) -> vec3<f32> {
    // Tilt disk plane
    var q = rel_pos;
    let rx = rot2(tilt_x);
    let yz = rx * q.yz;
    q = vec3<f32>(q.x, yz.x, yz.y);
    let rz = rot2(tilt_z);
    let xy = rz * q.xy;
    q = vec3<f32>(xy.x, xy.y, q.z);

    let r_xz = length(q.xz);
    let inner = bh_r * 1.38;
    let outer = bh_r * 5.2;

    if (r_xz < inner * 0.85 || r_xz > outer || abs(q.y) > bh_r * 0.9) {
        return vec3<f32>(0.0);
    }

    let radial = smoothstep(inner, inner + bh_r * 0.55, r_xz)
               * (1.0 - smoothstep(outer * 0.52, outer, r_xz));
    let thickness = mix(0.065, 0.24, clamp((r_xz - inner) / (outer - inner), 0.0, 1.0)) * bh_r;
    let vertical = exp(-(q.y * q.y) / max(thickness * thickness, 1e-4));

    if (radial * vertical < 0.002) {
        return vec3<f32>(0.0);
    }

    // Swirl angle & Keplerian shear
    let angle = atan2(q.z, q.x);
    let swirl = angle + spin_dir * (3.6 / sqrt(max(r_xz, 0.2))) - spin_dir * t * 2.4;
    let n_uv = vec2<f32>(swirl * 1.6, r_xz * 4.2 - t * 0.7);
    let filaments = fbm2(n_uv);
    let bands = 0.55 + 0.45 * sin(r_xz * 14.0 - t * 3.8 + filaments * 5.0);

    // Relativistic Doppler beaming (brighter on approaching side)
    let doppler = clamp(0.72 + 0.55 * (q.x / max(r_xz, 0.1)) * spin_dir, 0.25, 1.55);

    let heat = clamp(1.0 - (r_xz - inner) / (outer - inner), 0.0, 1.0);
    let col = mix(base_cool, base_hot, pow(heat, 1.45)) + vec3<f32>(0.85, 0.90, 1.0) * pow(heat, 4.5);

    let density = radial * vertical * (0.35 + 0.95 * filaments) * bands * doppler;
    return col * density * intensity;
}

// -----------------------------------------------------------------------------
// Core 3D dual-singularity raymarcher (geodesic bending + duel beams + merger)
// -----------------------------------------------------------------------------

fn render_spacetime(screen_uv: vec2<f32>, t: f32, max_steps: i32) -> vec3<f32> {
    let aspect = u.width / max(u.height, 1.0);
    let p = vec2<f32>((screen_uv.x - 0.5) * aspect, 0.5 - screen_uv.y) * 2.0;

    // Phase envelopes:
    // Phase 1:  0..6s  -> binary orbital inspiral
    // Phase 2:  6..13s -> relativistic plasma duel + impacts + camera shake
    // Phase 3: 13..17s -> critical instability, merger, spacetime breakdown
    let p2 = smoothstep(5.6, 6.8, t);
    let p3 = smoothstep(12.8, 14.2, t);
    let merger = smoothstep(13.2, 16.4, t);
    let chaos = clamp(smoothstep(13.0, 16.9, t) + u.collapse_boost, 0.0, 1.5);

    // Binary orbit parameters (spiraling inward as time progresses)
    let base_sep = mix(2.75, 1.55, smoothstep(0.0, 6.2, t));
    let duel_sep = mix(base_sep, 1.15, smoothstep(6.0, 13.0, t));
    let sep = mix(duel_sep, 0.06, merger * merger);

    // Accelerating orbital angular velocity
    let omega = 0.55 * t + 0.055 * t * t + 0.0042 * t * t * t;
    let orbit_dir = vec3<f32>(cos(omega), 0.14 * sin(omega * 1.7) * (1.0 - merger * 0.6), sin(omega));
    let bh1 = orbit_dir * sep;
    let bh2 = -orbit_dir * sep;

    // Event horizon radii (grow slightly upon merger & oscillate wildly in phase 3)
    let wobble = 1.0 + 0.14 * p3 * sin(t * 34.0) * cos(t * 19.0);
    let r1 = mix(0.42, 0.64, merger) * wobble;
    let r2 = mix(0.39, 0.64, merger) * (2.0 - wobble);

    // Duel beam pulse timing in Phase 2 & early Phase 3
    let duel_active = p2 * (1.0 - smoothstep(14.5, 16.2, t));
    let fire_cycle = sin(t * 4.4) * 0.5 + 0.5;
    let beam_pulse = pow(fire_cycle, 2.2) * duel_active;
    let impact_pulse = pow(max(sin(t * 4.4 - 0.55), 0.0), 5.0) * duel_active;
    let super_flare = smoothstep(13.8, 16.7, t);

    // Camera setup with slow cinematic orbit + impact shake
    let cam_ang = 0.28 * t + 0.35 * sin(t * 0.31);
    let cam_dist = mix(8.8, 6.3, smoothstep(0.0, 13.5, t)) - 1.1 * super_flare;
    var ro = vec3<f32>(
        sin(cam_ang) * cam_dist,
        1.55 + 0.55 * sin(t * 0.42) - 0.45 * p3,
        cos(cam_ang) * cam_dist
    );

    // Camera shake from plasma duel hits and Phase 3 instability
    let shake_amp = impact_pulse * 0.22 + chaos * chaos * 0.35;
    let shake_vec = vec3<f32>(
        sin(t * 57.3) * cos(t * 31.7),
        cos(t * 63.1) * sin(t * 27.9),
        sin(t * 43.9)
    ) * shake_amp;
    ro = ro + shake_vec;

    let look_at = shake_vec * 0.35;
    let forward = normalize(look_at - ro);
    let right = normalize(cross(forward, vec3<f32>(0.0, 1.0, 0.0)));
    let up = cross(right, forward);

    let fov = mix(1.48, 1.25, chaos * 0.5);
    var rd = normalize(forward * fov + right * p.x + up * p.y);
    var pos = ro;

    var accum = vec3<f32>(0.0);
    var absorbed = false;

    // Gravitational lensing strength intensifies as the duel escalates
    let grav_k = 0.26 + 0.09 * p2 + 0.16 * p3;

    // Adaptive geodesic raymarching (fast on older 2GB GPUs)
    for (var i = 0; i < max_steps; i = i + 1) {
        let to1 = bh1 - pos;
        let to2 = bh2 - pos;
        let d1 = length(to1);
        let d2 = length(to2);
        let min_d = min(d1, d2);

        // Event horizon capture
        if (d1 < r1 || d2 < r2) {
            absorbed = true;
            // Thin blinding photon-ring rim right at capture
            let rim_col = select(
                vec3<f32>(0.35, 0.85, 1.4),
                vec3<f32>(1.4, 0.65, 0.25),
                d1 < r1
            );
            accum = accum + rim_col * (0.28 + 0.5 * p3);
            break;
        }

        // Escaped well outside the system -> sample lensed cosmos
        if (length(pos) > 22.0 && i > 10) {
            break;
        }

        // Adaptive step size: tiny near photon spheres, larger in open space
        let step_size = clamp(min_d * 0.16, 0.045, 0.42);

        // Relativistic gravitational deflection from both black holes
        let inv1 = 1.0 / max(d1 * d1, 0.08);
        let inv2 = 1.0 / max(d2 * d2, 0.08);
        let bend = (to1 * (inv1 * (1.0 + 0.55 * r1 / max(d1, 0.2)))
                  + to2 * (inv2 * (1.0 + 0.55 * r2 / max(d2, 0.2)))) * grav_k * step_size;
        rd = normalize(rd + bend);

        // Photon sphere halo glow around each singularity
        let halo1 = exp(-abs(d1 - r1 * 1.28) * 7.5) * step_size;
        let halo2 = exp(-abs(d2 - r2 * 1.28) * 7.5) * step_size;
        accum = accum + vec3<f32>(1.5, 0.72, 0.28) * halo1 * (0.85 + 0.7 * p2);
        accum = accum + vec3<f32>(0.32, 0.82, 1.65) * halo2 * (0.85 + 0.7 * p2);

        // Volumetric accretion disks (gold/crimson vs cyan/violet)
        let disk_boost = 1.0 + 0.45 * p2 + 0.9 * p3;
        accum = accum + eval_disk(
            -to1, r1, t, 0.34, 0.16,
            vec3<f32>(1.65, 0.78, 0.24),
            vec3<f32>(0.85, 0.14, 0.08),
            1.0,
            step_size * 2.15 * disk_boost
        );
        accum = accum + eval_disk(
            -to2, r2, t, -0.30, -0.18,
            vec3<f32>(0.38, 0.92, 1.75),
            vec3<f32>(0.34, 0.12, 0.95),
            -1.0,
            step_size * 2.15 * disk_boost
        );

        // Phase 2: Relativistic plasma beams & crackling energy discharges between BH1 and BH2
        if (duel_active > 0.01 && sep > 0.18) {
            let seg = dist_segment(pos, bh1, bh2);
            let seg_d = seg.x;
            let seg_t = seg.y;

            if (seg_d < 1.35) {
                // Helical beam modulation + jagged arc displacement
                let wave = sin(seg_t * 24.0 - t * 28.0) * 0.08
                         + cos(seg_t * 43.0 + t * 37.0) * 0.04;
                let arc_n = noise3(pos * 5.2 + vec3<f32>(t * 14.0, -t * 11.0, t * 9.0)) - 0.5;
                let core_d = max(seg_d - abs(wave) * 0.4, 0.0);

                // Core relativistic lance
                let beam_core = exp(-core_d * core_d * (55.0 - 25.0 * beam_pulse));
                // Crackling lightning sheath
                let lightning_d = abs(seg_d - (0.14 + 0.22 * abs(arc_n)));
                let lightning = exp(-lightning_d * 28.0) * smoothstep(0.15, 0.5, abs(arc_n));

                let beam_col = mix(
                    vec3<f32>(1.8, 0.75, 0.25),
                    vec3<f32>(0.35, 0.95, 2.0),
                    smoothstep(0.2, 0.8, seg_t + 0.18 * sin(t * 9.0))
                );
                let energy = (beam_core * (0.85 + 2.2 * beam_pulse) + lightning * (1.2 + 1.8 * duel_active))
                           * duel_active * step_size * 2.8;
                accum = accum + (beam_col + vec3<f32>(0.9, 0.95, 1.0) * beam_core * 0.8) * energy;
            }

            // Midpoint plasma clash shockwave sphere & burst
            let mid_d = length(pos);
            let clash_core = exp(-mid_d * mid_d * 4.2) * (0.45 + 2.6 * impact_pulse) * duel_active;
            let shock_r = fract(t * 0.9) * 3.4;
            let shock_ring = exp(-abs(mid_d - shock_r) * 14.0) * (1.0 - shock_r / 3.4) * duel_active;
            accum = accum + vec3<f32>(1.45, 0.88, 1.65) * (clash_core + shock_ring * 1.35) * step_size * 2.6;
        }

        // Phase 3: Critical merger singularity core & violent polar jets
        if (super_flare > 0.01) {
            let r_center = length(pos);
            let jet_r = length(pos.xz);
            let jet = exp(-jet_r * jet_r * 9.0) * exp(-abs(pos.y) * 0.32) * super_flare;
            let flare = exp(-r_center * 1.45) * super_flare * (1.6 + 1.4 * sin(t * 42.0));
            accum = accum + vec3<f32>(1.5, 0.75, 1.85) * (jet * 1.6 + flare) * step_size * 2.2;
        }

        pos = pos + rd * step_size;
    }

    if (!absorbed) {
        accum = accum + sample_cosmos(rd, t, chaos);
    }

    return accum;
}

// ACES-inspired filmic tonemap
fn tonemap(col: vec3<f32>) -> vec3<f32> {
    let a = vec3<f32>(2.51);
    let b = vec3<f32>(0.03);
    let c = vec3<f32>(2.43);
    let d = vec3<f32>(0.59);
    let e = vec3<f32>(0.14);
    return clamp((col * (a * col + b)) / (col * (c * col + d) + e), vec3<f32>(0.0), vec3<f32>(1.0));
}

// -----------------------------------------------------------------------------
// Fragment shader: orchestrates Phase 3 GPU meltdown, chromatic aberration,
// UV tearing, flickering, and fake "NaN-blocks"
// -----------------------------------------------------------------------------

@fragment
fn fs_main(fin: VertexOut) -> @location(0) vec4<f32> {
    let t = u.time;
    let base_uv = fin.uv;

    // Glitch intensity ramps aggressively across Phase 3 (13s..17s)
    let g_raw = clamp(smoothstep(12.8, 16.85, t) + u.collapse_boost, 0.0, 1.25);
    let glitch = g_raw * g_raw;

    // Subtle battle distortion during Phase 2 impacts too
    let p2_hit = smoothstep(6.0, 13.0, t) * pow(max(sin(t * 4.4 - 0.55), 0.0), 6.0);

    var uv = base_uv;

    // 1. Horizontal scanline tearing & UV block shear (Phase 3)
    if (glitch > 0.005) {
        let time_step = floor(t * 24.0);
        let slice_y = floor(uv.y * mix(18.0, 54.0, glitch));
        let slice_rnd = hash21(vec2<f32>(slice_y, time_step));
        if (slice_rnd > (0.94 - glitch * 0.42)) {
            let shift = (hash21(vec2<f32>(slice_y + 13.7, time_step * 1.3)) - 0.5) * 0.28 * glitch;
            uv.x = fract(uv.x + shift);
        }

        // Quantized block warp
        let block_id = floor(uv * vec2<f32>(16.0, 9.0));
        let block_rnd = hash21(block_id + vec2<f32>(time_step * 0.7, time_step * 1.9));
        if (block_rnd > (0.96 - glitch * 0.28)) {
            uv = uv + (vec2<f32>(
                hash21(block_id + vec2<f32>(time_step)),
                hash21(block_id * 1.7 - vec2<f32>(time_step))
            ) - vec2<f32>(0.5)) * 0.14 * glitch;
        }
    }

    // 2. Render core 3D scene
    var col = render_spacetime(uv, t, 68);

    // 3. Aggressive chromatic aberration (radial + horizontal RGB split)
    let radial_vec = uv - vec2<f32>(0.5);
    let ca_strength = 0.003 + p2_hit * 0.012 + glitch * 0.055;
    if (ca_strength > 0.006) {
        let ca_off = radial_vec * ca_strength + vec2<f32>(ca_strength * 0.85 * sin(t * 47.0), 0.0);
        let col_r = render_spacetime(uv + ca_off, t, 42);
        let col_b = render_spacetime(uv - ca_off, t, 42);
        col = vec3<f32>(col_r.r, col.g, col_b.b);
    }

    // Tonemap + subtle vignette
    col = tonemap(col);
    let vig = 1.0 - dot(radial_vec, radial_vec) * 0.55;
    col = col * clamp(vig, 0.35, 1.0);

    // 4. Phase 3: Flickering, scanlines, color inversion strobes, and fake "NaN-blocks"
    if (glitch > 0.01) {
        let frame_id = floor(t * 30.0);

        // High-frequency CRT/GPU bus scanline interference
        let scan = 0.90 + 0.10 * sin(base_uv.y * u.height * 1.5 + t * 80.0);
        col = col * mix(1.0, scan, clamp(glitch * 1.4, 0.0, 1.0));

        // Strobe flicker & brief inverted frames right before panic
        let strobe = hash11(frame_id * 19.31);
        if (strobe > (0.96 - glitch * 0.18)) {
            col = vec3<f32>(1.0) - col * 1.15;
        } else if (strobe < glitch * 0.08) {
            col = col * 0.18;
        }

        // Fake "NaN-blocks" (corrupted 16x16 & 32x32 pixel tiles: dead black NaN squares,
        // hot magenta/cyan uninitialized VRAM blocks, and blinding white overflow tiles)
        let tile_big = floor(base_uv * vec2<f32>(24.0, 14.0));
        let nan_big = hash21(tile_big + vec2<f32>(floor(t * 16.0), floor(t * 7.0)));
        if (nan_big > (0.975 - glitch * 0.24)) {
            let mode = hash21(tile_big * 3.1 + vec2<f32>(frame_id));
            if (mode < 0.42) {
                // Classic GPU NaN black-hole tile
                col = vec3<f32>(0.0, 0.0, 0.0);
            } else if (mode < 0.68) {
                // Corrupted magenta/cyan register garbage
                col = select(vec3<f32>(1.0, 0.0, 0.85), vec3<f32>(0.0, 1.0, 0.95), mode < 0.55);
            } else if (mode < 0.85) {
                // Striped VRAM corruption inside tile
                let stripe = step(0.5, fract((base_uv.x * 160.0 + base_uv.y * 80.0) + frame_id * 0.17));
                col = mix(vec3<f32>(0.02, 0.0, 0.05), vec3<f32>(1.0, 0.15, 0.4), stripe);
            } else {
                // Infinity whiteout tile
                col = vec3<f32>(1.0, 1.0, 1.0);
            }
        }

        // Smaller fine-grained NaN pixel clusters near 16..17s
        let tile_small = floor(base_uv * vec2<f32>(72.0, 42.0));
        let nan_small = hash21(tile_small + vec2<f32>(frame_id * 1.3, frame_id * 2.7));
        if (nan_small > (0.985 - glitch * 0.20)) {
            let c_pick = hash21(tile_small + vec2<f32>(7.7));
            col = select(vec3<f32>(0.0), vec3<f32>(1.0, 0.05, 0.9), c_pick > 0.55);
        }

        // Final 0.35s blinding overload flash right before Rust panic!()
        let final_overload = smoothstep(16.65, 17.0, t) + u.collapse_boost * 0.6;
        col = mix(col, vec3<f32>(1.0, 0.92, 1.0), clamp(final_overload * 0.65, 0.0, 0.85));
    }

    // Gamma encode for non-sRGB fallback safety (surface is sRGB, so keep linear->sRGB clean)
    return vec4<f32>(clamp(col, vec3<f32>(0.0), vec3<f32>(1.0)), 1.0);
}
