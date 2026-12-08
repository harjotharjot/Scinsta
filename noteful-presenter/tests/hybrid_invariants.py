#!/usr/bin/env python3
"""Pure-policy regression checks. These are not iOS runtime or GPU tests."""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]

def accept(frame, viewport, px, expected, actual, edit_blocked=False):
    if expected != actual or edit_blocked:
        return False
    x,y,w,h,pw,ph = frame
    a,b,c,d = viewport
    sx,sy = px
    if min(w,h,c,d,sx,sy) <= 0:
        return False
    return (x <= a + .25/sx and y <= b + .25/sy and
            x+w >= a+c-.25/sx and y+h >= b+d-.25/sy and
            min(pw/(w*sx),ph/(h*sy)) >= .999)

class GateTests(unittest.TestCase):
    def setUp(self):
        self.frame = (0,0,100,100,200,200)
        self.view = (5,5,90,90)
        self.key = (1,2,3,4,5)  # page, base rep, object rep, style, edit generation
    def test_exact(self):
        self.assertTrue(accept(self.frame,self.view,(2,2),self.key,self.key))
    def test_undersampled(self):
        self.assertFalse(accept(self.frame,self.view,(2.1,2),self.key,self.key))
    def test_partial(self):
        self.assertFalse(accept(self.frame,(0,0,110,100),(2,2),self.key,self.key))
    def test_small_subpixel_tolerance(self):
        self.assertTrue(accept(self.frame,(-.1,0,100,100),(2,2),self.key,self.key))
    def test_ink_revision(self):
        self.assertFalse(accept(self.frame,self.view,(2,2),self.key,(1,2,9,4,5)))
    def test_page_switch(self):
        self.assertFalse(accept(self.frame,self.view,(2,2),self.key,(9,2,3,4,5)))
    def test_edit_epoch(self):
        self.assertFalse(accept(self.frame,self.view,(2,2),self.key,(1,2,3,4,6)))
    def test_live_ink(self):
        self.assertFalse(accept(self.frame,self.view,(2,2),self.key,self.key,True))
    def test_style(self):
        self.assertFalse(accept(self.frame,self.view,(2,2),self.key,(1,2,3,9,5)))
    def test_native_passes(self):
        s=(ROOT/'NFViewportHybrid.m').read_text()
        self.assertIn('payload->drawFlags=payload->drawMode?:1;',s)
        self.assertIn('const uint64_t modes[]={15,0,1}',s)
        self.assertIn('payload->drawFlags=14;',s)
        self.assertIn('a.objects==b.objects',s)
        self.assertIn('nativeReferenceTiles(container,rect,sx,sy)',s)
        self.assertIn('gridSamples(tiles,rect,sx,sy,&why)',s)
        self.assertIn('renderPagePixels(&p,sample.rect,sample.w,sample.h)',s)
        self.assertIn('NFCompareNativeImages(frame,sample.image.CGImage,&detail)',s)
        self.assertIn('[container addSublayer:cover]',s)
        self.assertIn('density<.999',s)
    def test_no_main_thread_gpu_wait(self):
        s=(ROOT/'NFMetalHybrid.m').read_text()
        self.assertNotIn('[l nextDrawable]',s)
        self.assertNotIn('[cmd waitUntilScheduled]',s)
        self.assertIn('NSThread.isMainThread||!scene',s)
        self.assertIn('releaseFrameProvider',s)
        self.assertIn('bufferBudget=192u*1024u*1024u',s)
    def test_native_grid_crop(self):
        import math
        # 512 pixels at a 7.25-pixel/model-unit tile grid. The viewport
        # lies on a different pinch grid; do not resample the reference.
        origin, scale, start, end = 3.75, 7.25, 9.213, 21.541
        x0 = math.floor((start-origin)*scale+1e-7)
        x1 = math.ceil((end-origin)*scale-1e-7)
        model_origin = origin+x0/scale
        model_width = (x1-x0)/scale
        self.assertLessEqual(model_origin,start)
        self.assertGreaterEqual(model_origin+model_width,end)
        self.assertAlmostEqual(model_width*scale,x1-x0)
    def test_independent_gate(self):
        s=(ROOT/'NFMetalHybrid.m').read_text()
        self.assertIn('independentCompare(candidate,reference,w,h,r)',s)
        self.assertIn('independent_local_failed_cells',s)

if __name__ == '__main__':
    unittest.main()
