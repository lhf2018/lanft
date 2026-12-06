// Command lanfticon renders the LanFT application icon.
//
// The artwork follows desktop/macos/GenerateIcon.swift: a dark rounded tile, a
// cyan and a blue device, and a gradient transfer badge on top. The same vector
// description is rasterised at every icon size so small sizes stay readable,
// then packed into a Windows .ico with 32-bit bitmaps.
package main

import (
	"bytes"
	"encoding/binary"
	"flag"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"math"
	"os"
	"path/filepath"
	"sort"
)

const designSize = 1024.0

type rgba struct {
	r, g, b, a float64
}

func rgb8(r, g, b int) rgba {
	return rgba{float64(r) / 255, float64(g) / 255, float64(b) / 255, 1}
}

func rgba8(r, g, b int, a float64) rgba {
	return rgba{float64(r) / 255, float64(g) / 255, float64(b) / 255, a}
}

func (c rgba) scaleAlpha(f float64) rgba {
	c.a *= f
	return c
}

func mix(a, b rgba, t float64) rgba {
	t = math.Max(0, math.Min(1, t))
	return rgba{
		a.r + (b.r-a.r)*t,
		a.g + (b.g-a.g)*t,
		a.b + (b.b-a.b)*t,
		a.a + (b.a-a.a)*t,
	}
}

func (c rgba) premultiplied() (float64, float64, float64, float64) {
	return c.r * c.a, c.g * c.a, c.b * c.a, c.a
}

func fromPremultiplied(r, g, b, a float64) rgba {
	if a <= 0 {
		return rgba{}
	}
	return rgba{r / a, g / a, b / a, a}
}

type canvas struct {
	size int
	pix  []rgba
}

func newCanvas(size int) *canvas {
	return &canvas{size: size, pix: make([]rgba, size*size)}
}

func (c *canvas) over(x, y int, src rgba, coverage float64) {
	if x < 0 || y < 0 || x >= c.size || y >= c.size {
		return
	}
	coverage = math.Max(0, math.Min(1, coverage))
	alpha := src.a * coverage
	if alpha <= 0 {
		return
	}
	dst := &c.pix[y*c.size+x]
	dst.r = src.r*alpha + dst.r*(1-alpha)
	dst.g = src.g*alpha + dst.g*(1-alpha)
	dst.b = src.b*alpha + dst.b*(1-alpha)
	dst.a = alpha + dst.a*(1-alpha)
}

// sdRoundRect returns the signed distance to a rounded rectangle centred at
// (cx, cy) with half extents (hw, hh) and corner radius r.
func sdRoundRect(px, py, cx, cy, hw, hh, r float64) float64 {
	r = math.Min(r, math.Min(hw, hh))
	qx := math.Abs(px-cx) - (hw - r)
	qy := math.Abs(py-cy) - (hh - r)
	ax := math.Max(qx, 0)
	ay := math.Max(qy, 0)
	return math.Hypot(ax, ay) + math.Min(math.Max(qx, qy), 0) - r
}

func sdSegment(px, py, x1, y1, x2, y2 float64) float64 {
	dx, dy := x2-x1, y2-y1
	length := math.Hypot(dx, dy)
	if length == 0 {
		return math.Hypot(px-x1, py-y1)
	}
	t := ((px-x1)*dx + (py-y1)*dy) / (length * length)
	t = math.Max(0, math.Min(1, t))
	return math.Hypot(px-(x1+t*dx), py-(y1+t*dy))
}

func coverageFromDistance(d float64) float64 {
	return math.Max(0, math.Min(1, 0.5-d))
}

// fillRoundRect paints every pixel inside a rounded rectangle. paint receives
// design-space coordinates so gradients can be evaluated per pixel.
func (c *canvas) fillRoundRect(x, y, w, h, r float64, paint func(px, py float64) rgba) {
	cx, cy := x+w/2, y+h/2
	hw, hh := w/2, h/2
	minX := int(math.Floor(x)) - 1
	maxX := int(math.Ceil(x + w))
	minY := int(math.Floor(y)) - 1
	maxY := int(math.Ceil(y + h))
	for py := minY; py <= maxY; py++ {
		for px := minX; px <= maxX; px++ {
			d := sdRoundRect(float64(px)+0.5, float64(py)+0.5, cx, cy, hw, hh, r)
			if cov := coverageFromDistance(d); cov > 0 {
				c.over(px, py, paint(float64(px)+0.5, float64(py)+0.5), cov)
			}
		}
	}
}

func (c *canvas) strokeRoundRect(x, y, w, h, r, width float64, col rgba) {
	cx, cy := x+w/2, y+h/2
	hw, hh := w/2, h/2
	half := width / 2
	minX := int(math.Floor(x-half)) - 1
	maxX := int(math.Ceil(x + w + half))
	minY := int(math.Floor(y-half)) - 1
	maxY := int(math.Ceil(y + h + half))
	for py := minY; py <= maxY; py++ {
		for px := minX; px <= maxX; px++ {
			d := math.Abs(sdRoundRect(float64(px)+0.5, float64(py)+0.5, cx, cy, hw, hh, r)) - half
			if cov := coverageFromDistance(d); cov > 0 {
				c.over(px, py, col, cov)
			}
		}
	}
}

func (c *canvas) fillCircle(cx, cy, radius float64, paint func(px, py float64) rgba) {
	minX := int(math.Floor(cx-radius)) - 1
	maxX := int(math.Ceil(cx + radius))
	minY := int(math.Floor(cy-radius)) - 1
	maxY := int(math.Ceil(cy + radius))
	for py := minY; py <= maxY; py++ {
		for px := minX; px <= maxX; px++ {
			d := math.Hypot(float64(px)+0.5-cx, float64(py)+0.5-cy) - radius
			if cov := coverageFromDistance(d); cov > 0 {
				c.over(px, py, paint(float64(px)+0.5, float64(py)+0.5), cov)
			}
		}
	}
}

func (c *canvas) strokeCircle(cx, cy, radius, width float64, col rgba) {
	half := width / 2
	minX := int(math.Floor(cx-radius-half)) - 1
	maxX := int(math.Ceil(cx + radius + half))
	minY := int(math.Floor(cy-radius-half)) - 1
	maxY := int(math.Ceil(cy + radius + half))
	for py := minY; py <= maxY; py++ {
		for px := minX; px <= maxX; px++ {
			d := math.Abs(math.Hypot(float64(px)+0.5-cx, float64(py)+0.5-cy)-radius) - half
			if cov := coverageFromDistance(d); cov > 0 {
				c.over(px, py, col, cov)
			}
		}
	}
}

func (c *canvas) line(x1, y1, x2, y2, width float64, col rgba) {
	half := width / 2
	minX := int(math.Floor(math.Min(x1, x2)-half)) - 1
	maxX := int(math.Ceil(math.Max(x1, x2) + half))
	minY := int(math.Floor(math.Min(y1, y2)-half)) - 1
	maxY := int(math.Ceil(math.Max(y1, y2) + half))
	for py := minY; py <= maxY; py++ {
		for px := minX; px <= maxX; px++ {
			d := sdSegment(float64(px)+0.5, float64(py)+0.5, x1, y1, x2, y2) - half
			if cov := coverageFromDistance(d); cov > 0 {
				c.over(px, py, col, cov)
			}
		}
	}
}

// render draws the icon at the design resolution for a given target pixel size.
// Stroke widths get thicker for tiny sizes so the mark survives 16x16.
func render(target int) *canvas {
	c := newCanvas(1024)
	stroke := math.Max(22, 1024*1.6/float64(target))

	// Background tile.
	topLeft := rgb8(15, 20, 25)
	mid := rgb8(22, 34, 53)
	bottomRight := rgb8(24, 31, 51)
	c.fillRoundRect(64, 64, 896, 896, 210, func(px, py float64) rgba {
		t := ((px-64)/896)*0.72 + ((py-64)/896)*0.28
		if t < 0.55 {
			return mix(topLeft, mid, t/0.55)
		}
		return mix(mid, bottomRight, (t-0.55)/0.45)
	})

	// Cyan and blue glows clipped to the tile.
	clip := func(px, py float64) float64 {
		return coverageFromDistance(sdRoundRect(px, py, 512, 512, 448, 448, 210))
	}
	cyan := rgba8(61, 214, 198, 1)
	blue := rgba8(91, 140, 255, 1)
	drawGlow := func(cx, cy, radius float64, glow rgba, alpha float64) {
		c.fillRoundRect(64, 64, 896, 896, 210, func(px, py float64) rgba {
			d := math.Hypot(px-cx, py-cy) / radius
			if d >= 1 {
				return rgba{}
			}
			fade := (1 - d) * (1 - d)
			return glow.scaleAlpha(alpha * fade * clip(px, py))
		})
	}
	drawGlow(189, 207, 760, cyan, 0.34)
	drawGlow(835, 817, 760, blue, 0.36)

	c.strokeRoundRect(64, 64, 896, 896, 210, 3, rgba8(255, 255, 255, 0.11))

	drawDevice := func(x, y, w, h float64, accent rgba) {
		c.fillRoundRect(x, y, w, h, 68, func(px, py float64) rgba { return rgba8(6, 12, 24, 0.74) })
		c.strokeRoundRect(x, y, w, h, 68, stroke, accent)
		c.fillRoundRect(x+46, y+58, w-92, h-116, 32, func(px, py float64) rgba {
			return rgba8(255, 255, 255, 0.07)
		})
		c.fillCircle(x+w/2, y+h-36, 9, func(px, py float64) rgba { return accent })
	}
	drawDevice(176, 272, 308, 480, cyan)
	drawDevice(540, 272, 308, 480, blue)

	c.fillCircle(512, 512, 158, func(px, py float64) rgba {
		t := ((px-354)/316)*0.5 + ((py-354)/316)*0.5
		return mix(cyan, blue, t)
	})
	c.strokeCircle(512, 512, 158, 5, rgba8(255, 255, 255, 0.24))

	arrowColor := rgb8(247, 251, 255)
	arrowWidth := math.Max(23, 1024*1.5/float64(target))
	drawArrow := func(ax, ay, bx, by, direction float64) {
		c.line(ax, ay, bx, by, arrowWidth, arrowColor)
		c.line(bx, by, bx-direction*42, by-40, arrowWidth, arrowColor)
		c.line(bx, by, bx-direction*42, by+40, arrowWidth, arrowColor)
	}
	// Right arrow on top, left arrow below, matching the macOS artwork.
	drawArrow(430, 466, 594, 466, 1)
	drawArrow(594, 558, 430, 558, -1)

	return c
}

// downsample box-filters the 1024px canvas into the requested icon size.
func (c *canvas) downsample(size int) *image.RGBA {
	img := image.NewRGBA(image.Rect(0, 0, size, size))
	scale := float64(c.size) / float64(size)
	for y := 0; y < size; y++ {
		for x := 0; x < size; x++ {
			var pr, pg, pb, pa float64
			x0 := int(float64(x) * scale)
			y0 := int(float64(y) * scale)
			x1 := int(float64(x+1) * scale)
			y1 := int(float64(y+1) * scale)
			count := 0
			for sy := y0; sy < y1; sy++ {
				for sx := x0; sx < x1; sx++ {
					r, g, b, a := c.pix[sy*c.size+sx].premultiplied()
					pr += r
					pg += g
					pb += b
					pa += a
					count++
				}
			}
			if count == 0 {
				continue
			}
			px := fromPremultiplied(pr/float64(count), pg/float64(count), pb/float64(count), pa/float64(count))
			img.SetRGBA(x, y, color.RGBA{
				R: uint8(math.Round(clamp01(px.r) * 255)),
				G: uint8(math.Round(clamp01(px.g) * 255)),
				B: uint8(math.Round(clamp01(px.b) * 255)),
				A: uint8(math.Round(clamp01(px.a) * 255)),
			})
		}
	}
	return img
}

func clamp01(v float64) float64 {
	return math.Max(0, math.Min(1, v))
}

// writeICO packs the images into a Windows icon file using 32-bit DIB entries.
func writeICO(path string, sizes []int, images map[int]*image.RGBA) error {
	type entry struct {
		data   []byte
		size   int
		offset int
	}
	entries := make([]entry, 0, len(sizes))
	buf := &bytes.Buffer{}
	header := make([]byte, 6)
	binary.LittleEndian.PutUint16(header[2:], 1)
	binary.LittleEndian.PutUint16(header[4:], uint16(len(sizes)))
	buf.Write(header)
	offset := 6 + 16*len(sizes)
	for _, size := range sizes {
		data := dibBytes(images[size], size)
		entries = append(entries, entry{data: data, size: size, offset: offset})
		offset += len(data)
	}
	for _, e := range entries {
		var dir [16]byte
		if e.size >= 256 {
			dir[0], dir[1] = 0, 0
		} else {
			dir[0], dir[1] = byte(e.size), byte(e.size)
		}
		binary.LittleEndian.PutUint16(dir[4:], 1)
		binary.LittleEndian.PutUint16(dir[6:], 32)
		binary.LittleEndian.PutUint32(dir[8:], uint32(len(e.data)))
		binary.LittleEndian.PutUint32(dir[12:], uint32(e.offset))
		buf.Write(dir[:])
	}
	for _, e := range entries {
		buf.Write(e.data)
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil && filepath.Dir(path) != "." {
		return err
	}
	return os.WriteFile(path, buf.Bytes(), 0o644)
}

func dibBytes(img *image.RGBA, size int) []byte {
	stride := size * 4
	maskStride := ((size + 31) / 32) * 4
	header := make([]byte, 40)
	binary.LittleEndian.PutUint32(header[0:], 40)
	binary.LittleEndian.PutUint32(header[4:], uint32(size))
	binary.LittleEndian.PutUint32(header[8:], uint32(size*2))
	binary.LittleEndian.PutUint16(header[12:], 1)
	binary.LittleEndian.PutUint16(header[14:], 32)
	binary.LittleEndian.PutUint32(header[20:], uint32(stride*size))
	out := make([]byte, 0, 40+stride*size+maskStride*size)
	out = append(out, header...)
	for y := size - 1; y >= 0; y-- {
		row := make([]byte, stride)
		for x := 0; x < size; x++ {
			c := img.RGBAAt(x, y)
			row[x*4+0] = c.B
			row[x*4+1] = c.G
			row[x*4+2] = c.R
			row[x*4+3] = c.A
		}
		out = append(out, row...)
	}
	// The AND mask is all zeros: the alpha channel decides transparency.
	out = append(out, make([]byte, maskStride*size)...)
	return out
}

func main() {
	out := flag.String("out", "lanft.ico", "output .ico path")
	pngOut := flag.String("png", "", "optional PNG preview path (256px)")
	flag.Parse()

	sizes := []int{16, 20, 24, 32, 40, 48, 64, 128, 256}
	sort.Ints(sizes)
	images := make(map[int]*image.RGBA, len(sizes))
	for _, size := range sizes {
		images[size] = render(size).downsample(size)
	}
	abs, _ := filepath.Abs(*out)
	if err := writeICO(abs, sizes, images); err != nil {
		fmt.Fprintln(os.Stderr, "write icon:", err)
		os.Exit(1)
	}
	if *pngOut != "" {
		pngAbs, _ := filepath.Abs(*pngOut)
		_ = os.MkdirAll(filepath.Dir(pngAbs), 0o755)
		file, err := os.Create(pngAbs)
		if err != nil {
			fmt.Fprintln(os.Stderr, "write png:", err)
			os.Exit(1)
		}
		if err := png.Encode(file, images[256]); err != nil {
			fmt.Fprintln(os.Stderr, "encode png:", err)
			os.Exit(1)
		}
		_ = file.Close()
	}
	fmt.Println("icon written:", abs)
}
