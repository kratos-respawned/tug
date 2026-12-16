//! Changed regions of a window and the pixels that cross for them. A window's surface and its subsurfaces are
//! flattened into one picture here, in the window's buffer pixels (the "canvas").

use crate::wire::Rect;

/// More separate rectangles than this cost more in headers and passes than one rectangle around them.
const RECT_LIMIT: usize = 16;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Area {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl Area {
    pub fn new(x: f64, y: f64, width: f64, height: f64) -> Self {
        Self { x, y, width, height }
    }

    /// The smallest whole-pixel rectangle that covers this area.
    fn covering(&self) -> Rect {
        let left = self.x.floor() as i32;
        let top = self.y.floor() as i32;
        let right = (self.x + self.width).ceil() as i32;
        let bottom = (self.y + self.height).ceil() as i32;
        Rect::new(left, top, right - left, bottom - top)
    }
}

/// One surface of the tree as the canvas sees it.
pub struct Layer<'a> {
    /// The buffer's memory from its first pixel, rows `stride` bytes apart.
    pub pixels: &'a [u8],
    pub stride: usize,
    /// The part of the buffer that is shown, in buffer pixels.
    pub source: Area,
    /// Where that part lands, in canvas pixels.
    pub place: Area,
    /// The buffer has no alpha channel (`XRGB8888`).
    pub opaque: bool,
    /// Bytes are R G B A, as Android's buffers are, instead of B G R A.
    pub rgba: bool,
}

impl Layer<'_> {
    /// Changed buffer pixels as the canvas rectangle they repaint.
    pub fn canvas_damage(&self, buffer: Rect) -> Rect {
        let across = self.place.width / self.source.width;
        let down = self.place.height / self.source.height;
        Area::new(
            self.place.x + (f64::from(buffer.x) - self.source.x) * across,
            self.place.y + (f64::from(buffer.y) - self.source.y) * down,
            f64::from(buffer.width) * across,
            f64::from(buffer.height) * down,
        )
        .covering()
    }

    /// The canvas pixels this layer covers.
    pub fn place_rect(&self) -> Rect {
        self.place.covering()
    }

    fn unscaled(&self) -> bool {
        self.place.width == self.source.width
            && self.place.height == self.source.height
            && self.place.x.fract() == 0.0
            && self.place.y.fract() == 0.0
            && self.source.x.fract() == 0.0
            && self.source.y.fract() == 0.0
    }
}

/// The changed part of a canvas, kept as a few rectangles inside it.
#[derive(Debug, Default)]
pub struct Damage {
    rects: Vec<Rect>,
}

impl Damage {
    pub fn add(&mut self, rect: Rect, canvas: (i32, i32)) {
        let Some(rect) = clip(rect, canvas) else { return };
        if self.rects.iter().any(|kept| contains(*kept, rect)) {
            return;
        }
        self.rects.retain(|kept| !contains(rect, *kept));
        self.rects.push(rect);
        if self.rects.len() > RECT_LIMIT {
            let around = self.rects.iter().copied().reduce(union).unwrap();
            self.rects = vec![around];
        }
    }

    pub fn whole(&mut self, canvas: (i32, i32)) {
        self.rects = vec![Rect::new(0, 0, canvas.0, canvas.1)];
    }

    pub fn take(&mut self) -> Vec<Rect> {
        std::mem::take(&mut self.rects)
    }
}

fn clip(rect: Rect, canvas: (i32, i32)) -> Option<Rect> {
    let left = rect.x.max(0);
    let top = rect.y.max(0);
    let right = (rect.x + rect.width).min(canvas.0);
    let bottom = (rect.y + rect.height).min(canvas.1);
    (right > left && bottom > top).then(|| Rect::new(left, top, right - left, bottom - top))
}

fn contains(outer: Rect, inner: Rect) -> bool {
    inner.x >= outer.x
        && inner.y >= outer.y
        && inner.x + inner.width <= outer.x + outer.width
        && inner.y + inner.height <= outer.y + outer.height
}

fn union(a: Rect, b: Rect) -> Rect {
    let left = a.x.min(b.x);
    let top = a.y.min(b.y);
    let right = (a.x + a.width).max(b.x + b.width);
    let bottom = (a.y + a.height).max(b.y + b.height);
    Rect::new(left, top, right - left, bottom - top)
}

/// The canvas pixels of `rects`, one after another, rows top to bottom, painted from `layers` bottom first.
/// An opaque layer's alpha byte is undefined, and the Mac blends with it even in an opaque layer, so it is set.
pub fn paint(layers: &[Layer], rects: &[Rect], out: &mut Vec<u8>) {
    for &rect in rects {
        let start = out.len();
        out.resize(start + (rect.width * rect.height * 4) as usize, 0);
        paint_rect(layers, rect, &mut out[start..], rect.width as usize * 4);
    }
}

/// The canvas pixels of `rects` written into the whole canvas `canvas`, rows `width` pixels long. Pixels no layer
/// covers become transparent, as in `paint`.
pub fn paint_canvas(layers: &[Layer], rects: &[Rect], canvas: &mut [u8], width: i32) {
    let stride = width as usize * 4;
    for &rect in rects {
        let target = &mut canvas[rect.y as usize * stride + rect.x as usize * 4..];
        let covered = layers
            .first()
            .is_some_and(|layer| layer.unscaled() && contains(layer.place_rect(), rect));
        if !covered {
            for row in 0..rect.height as usize {
                target[row * stride..row * stride + rect.width as usize * 4].fill(0);
            }
        }
        paint_rect(layers, rect, target, stride);
    }
}

/// One rectangle into `target`, which starts at the rectangle's top-left pixel and has rows `stride` bytes apart.
fn paint_rect(layers: &[Layer], rect: Rect, target: &mut [u8], stride: usize) {
    for (index, layer) in layers.iter().enumerate() {
        let replace = index == 0 || layer.opaque;
        paint_layer(layer, rect, target, stride, replace, layer.opaque);
    }
}

fn paint_layer(layer: &Layer, rect: Rect, target: &mut [u8], stride: usize, replace: bool, force_alpha: bool) {
    let Some(covered) = clip_to(rect, layer.place.covering()) else {
        return;
    };
    let across = layer.source.width / layer.place.width;
    let down = layer.source.height / layer.place.height;
    let source_column = |x: i32| -> Option<usize> {
        let column = (layer.source.x + (f64::from(x) + 0.5 - layer.place.x) * across).floor();
        (column >= layer.source.x && column < layer.source.x + layer.source.width).then_some(column as usize)
    };
    let source_row = |y: i32| -> Option<usize> {
        let row = (layer.source.y + (f64::from(y) + 0.5 - layer.place.y) * down).floor();
        (row >= layer.source.y && row < layer.source.y + layer.source.height).then_some(row as usize)
    };
    let unscaled = layer.unscaled();
    for y in covered.y..covered.y + covered.height {
        let Some(row) = source_row(y) else { continue };
        let line = &layer.pixels[row * layer.stride..];
        let at = (y - rect.y) as usize * stride + (covered.x - rect.x) as usize * 4;
        let out = &mut target[at..at + covered.width as usize * 4];
        if unscaled {
            let first = source_column(covered.x).unwrap_or(0) * 4;
            let input = &line[first..first + out.len()];
            if layer.rgba {
                for (pixel, source) in out.chunks_exact_mut(4).zip(input.chunks_exact(4)) {
                    put(pixel, &bgra(source), replace, force_alpha);
                }
            } else if replace && force_alpha {
                for (pixel, source) in out.chunks_exact_mut(4).zip(input.chunks_exact(4)) {
                    let value = u32::from_le_bytes(source.try_into().unwrap()) | 0xff00_0000;
                    pixel.copy_from_slice(&value.to_le_bytes());
                }
            } else if replace {
                out.copy_from_slice(input);
            } else {
                for (pixel, source) in out.chunks_exact_mut(4).zip(input.chunks_exact(4)) {
                    put(pixel, source, replace, force_alpha);
                }
            }
        } else {
            for (x, pixel) in (covered.x..).zip(out.chunks_exact_mut(4)) {
                if let Some(column) = source_column(x) {
                    let source = &line[column * 4..column * 4 + 4];
                    if layer.rgba {
                        put(pixel, &bgra(source), replace, force_alpha);
                    } else {
                        put(pixel, source, replace, force_alpha);
                    }
                }
            }
        }
    }
}

fn bgra(rgba: &[u8]) -> [u8; 4] {
    [rgba[2], rgba[1], rgba[0], rgba[3]]
}

/// Source over destination, both premultiplied B G R A.
fn put(pixel: &mut [u8], source: &[u8], replace: bool, force_alpha: bool) {
    if replace || force_alpha {
        pixel.copy_from_slice(source);
        if force_alpha {
            pixel[3] = 255;
        }
        return;
    }
    let keep = 255 - u32::from(source[3]);
    for channel in 0..4 {
        pixel[channel] = (u32::from(source[channel]) + (u32::from(pixel[channel]) * keep + 127) / 255) as u8;
    }
}

fn clip_to(rect: Rect, inside: Rect) -> Option<Rect> {
    let left = rect.x.max(inside.x);
    let top = rect.y.max(inside.y);
    let right = (rect.x + rect.width).min(inside.x + inside.width);
    let bottom = (rect.y + rect.height).min(inside.y + inside.height);
    (right > left && bottom > top).then(|| Rect::new(left, top, right - left, bottom - top))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn solid(width: usize, height: usize, pixel: [u8; 4]) -> Vec<u8> {
        pixel.repeat(width * height)
    }

    fn pixel_at(out: &[u8], rect: Rect, x: i32, y: i32) -> [u8; 4] {
        let at = ((y - rect.y) * rect.width + (x - rect.x)) as usize * 4;
        out[at..at + 4].try_into().unwrap()
    }

    #[test]
    fn many_small_changes_become_one_rectangle_around_them() {
        let canvas = (800, 600);
        let mut damage = Damage::default();
        damage.add(Rect::new(10, 10, 20, 20), canvas);
        damage.add(Rect::new(12, 12, 4, 4), canvas);
        damage.add(Rect::new(790, 590, 50, 50), canvas);
        damage.add(Rect::new(-5, -5, 2, 2), canvas);
        assert_eq!(
            damage.take(),
            vec![Rect::new(10, 10, 20, 20), Rect::new(790, 590, 10, 10)]
        );

        for i in 0..=RECT_LIMIT as i32 {
            damage.add(Rect::new(i * 30, i * 20, 10, 10), canvas);
        }
        assert_eq!(damage.take(), vec![Rect::new(0, 0, 490, 330)]);
        assert!(damage.take().is_empty());
    }

    #[test]
    fn a_canvas_gets_the_pixels_of_a_frame_at_their_place_and_keeps_the_rest() {
        let parent: Vec<u8> = (0..16 * 8).flat_map(|i| [i as u8, 0, 200, 255]).collect();
        let child = solid(2, 2, [0, 100, 0, 128]);
        let zoomed = solid(2, 2, [9, 9, 9, 255]);
        let layers = [
            Layer {
                pixels: &parent,
                stride: 64,
                source: Area::new(0.0, 0.0, 16.0, 8.0),
                place: Area::new(0.0, 0.0, 16.0, 8.0),
                opaque: false,
                rgba: false,
            },
            Layer {
                pixels: &child,
                stride: 8,
                source: Area::new(0.0, 0.0, 2.0, 2.0),
                place: Area::new(4.0, 2.0, 2.0, 2.0),
                opaque: false,
                rgba: false,
            },
            Layer {
                pixels: &zoomed,
                stride: 8,
                source: Area::new(0.0, 0.0, 2.0, 2.0),
                place: Area::new(12.0, 4.0, 4.0, 4.0),
                opaque: true,
                rgba: false,
            },
        ];
        let rects = [Rect::new(3, 1, 4, 4), Rect::new(0, 7, 16, 1), Rect::new(11, 3, 5, 5)];
        let mut packed = Vec::new();
        paint(&layers, &rects, &mut packed);
        let untouched = [7, 7, 7, 7];
        let mut canvas = untouched.repeat(16 * 8);
        paint_canvas(&layers, &rects, &mut canvas, 16);

        let mut offset = 0;
        for rect in rects {
            for y in rect.y..rect.y + rect.height {
                let at = ((y * 16 + rect.x) * 4) as usize;
                let row = (rect.width * 4) as usize;
                assert_eq!(
                    canvas[at..at + row],
                    packed[offset..offset + row],
                    "row {y} of {rect:?}"
                );
                offset += row;
            }
        }
        let damaged = |x: i32, y: i32| {
            rects
                .iter()
                .any(|r| x >= r.x && x < r.x + r.width && y >= r.y && y < r.y + r.height)
        };
        for y in 0..8 {
            for x in 0..16 {
                let at = ((y * 16 + x) * 4) as usize;
                if !damaged(x, y) {
                    assert_eq!(canvas[at..at + 4], untouched, "({x}, {y}) is outside the damage");
                }
            }
        }
    }

    #[test]
    fn a_subsurface_with_alpha_blends_over_its_parent_and_damages_only_its_place() {
        let parent = solid(8, 8, [0, 0, 200, 255]);
        let child = solid(2, 2, [0, 100, 0, 128]);
        let layers = [
            Layer {
                pixels: &parent,
                stride: 32,
                source: Area::new(0.0, 0.0, 8.0, 8.0),
                place: Area::new(0.0, 0.0, 8.0, 8.0),
                opaque: false,
                rgba: false,
            },
            Layer {
                pixels: &child,
                stride: 8,
                source: Area::new(0.0, 0.0, 2.0, 2.0),
                place: Area::new(4.0, 2.0, 2.0, 2.0),
                opaque: false,
                rgba: false,
            },
        ];
        let changed = layers[1].canvas_damage(Rect::new(0, 0, 2, 2));
        assert_eq!(changed, Rect::new(4, 2, 2, 2));

        let rect = Rect::new(3, 1, 4, 4);
        let mut out = Vec::new();
        paint(&layers, &[rect], &mut out);
        assert_eq!(out.len(), 4 * 4 * 4);
        assert_eq!(pixel_at(&out, rect, 3, 1), [0, 0, 200, 255], "outside the child");
        assert_eq!(
            pixel_at(&out, rect, 4, 2),
            [0, 100, 100, 255],
            "half of the parent shows through"
        );
    }

    #[test]
    fn a_viewport_that_scales_a_double_size_buffer_maps_damage_and_pixels() {
        let mut buffer = solid(8, 4, [1, 2, 3, 255]);
        buffer[(8 + 7) * 4..(8 + 7) * 4 + 4].copy_from_slice(&[9, 9, 9, 255]);
        let layer = Layer {
            pixels: &buffer,
            stride: 32,
            source: Area::new(0.0, 0.0, 8.0, 4.0),
            place: Area::new(0.0, 0.0, 8.0, 4.0),
            opaque: true,
            rgba: false,
        };
        assert_eq!(layer.canvas_damage(Rect::new(7, 1, 1, 1)), Rect::new(7, 1, 1, 1));

        let halved = Layer {
            place: Area::new(0.0, 0.0, 4.0, 2.0),
            ..layer
        };
        assert_eq!(halved.canvas_damage(Rect::new(7, 1, 1, 1)), Rect::new(3, 0, 1, 1));
        let rect = Rect::new(0, 0, 4, 2);
        let mut out = Vec::new();
        paint(&[halved], &[rect], &mut out);
        assert_eq!(
            pixel_at(&out, rect, 3, 0),
            [9, 9, 9, 255],
            "nearest pixel of the 2 by 2 block"
        );
        assert_eq!(pixel_at(&out, rect, 0, 1), [1, 2, 3, 255]);
    }

    #[test]
    fn rgba_layers_come_out_bgra_at_any_scale_and_under_blending() {
        let android = solid(2, 2, [10, 20, 30, 255]);
        let layer = Layer {
            pixels: &android,
            stride: 8,
            source: Area::new(0.0, 0.0, 2.0, 2.0),
            place: Area::new(0.0, 0.0, 2.0, 2.0),
            opaque: false,
            rgba: true,
        };
        let halved = Layer {
            place: Area::new(0.0, 0.0, 1.0, 1.0),
            ..layer
        };
        let half_covered = [0u8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
        let below = Layer {
            pixels: &half_covered,
            stride: 8,
            source: Area::new(0.0, 0.0, 2.0, 2.0),
            place: Area::new(0.0, 0.0, 2.0, 2.0),
            opaque: false,
            rgba: false,
        };
        let rect = Rect::new(0, 0, 2, 2);
        for layers in [vec![layer], vec![below, halved]] {
            let mut out = Vec::new();
            paint(&layers, &[rect], &mut out);
            assert_eq!(pixel_at(&out, rect, 0, 0), [30, 20, 10, 255]);
        }
    }

    #[test]
    fn opaque_layers_get_a_full_alpha_byte_alone_and_flattened() {
        let below = solid(2, 1, [5, 5, 5, 0]);
        let lone = [Layer {
            pixels: &below,
            stride: 8,
            source: Area::new(0.0, 0.0, 2.0, 1.0),
            place: Area::new(0.0, 0.0, 2.0, 1.0),
            opaque: true,
            rgba: false,
        }];
        let rect = Rect::new(0, 0, 2, 1);
        let mut out = Vec::new();
        paint(&lone, &[rect], &mut out);
        assert_eq!(out, [5, 5, 5, 255, 5, 5, 5, 255]);

        let cursor = [0u8, 0, 0, 0];
        let stacked = [
            Layer {
                pixels: &cursor,
                stride: 4,
                source: Area::new(0.0, 0.0, 1.0, 1.0),
                place: Area::new(1.0, 0.0, 1.0, 1.0),
                opaque: false,
                rgba: false,
            },
            Layer {
                pixels: &below,
                stride: 8,
                source: Area::new(0.0, 0.0, 2.0, 1.0),
                place: Area::new(0.0, 0.0, 2.0, 1.0),
                opaque: true,
                rgba: false,
            },
        ];
        out.clear();
        paint(&stacked, &[rect], &mut out);
        assert_eq!(out, [5, 5, 5, 255, 5, 5, 5, 255]);
    }
}
