package local.screenrelay.tv;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RadialGradient;
import android.graphics.Shader;
import android.view.View;

/** Two versions of the same dusk landscape, drawn at TV resolution. */
final class Artwork extends View {
    private final Paint brush = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Shader halo = new RadialGradient(214, 172, 169, 0x3852daa9, 0x0052daa9, Shader.TileMode.CLAMP);

    Artwork(Context context) { super(context); }

    private void solid(int color) {
        brush.setShader(null);
        brush.setStyle(Paint.Style.FILL);
        brush.setColor(color);
    }

    private void panel(Canvas canvas, float x, float y, float width, float height, float radius, int color) {
        solid(color);
        canvas.drawRoundRect(x, y, x + width, y + height, radius, radius, brush);
    }

    private void landscape(Canvas canvas, int x, int y, int width) {
        canvas.save();
        canvas.translate(x, y);
        canvas.scale(width / 256f, width / 256f);
        Path path = new Path();
        path.addRoundRect(0, 0, 256, 144, 5, 5, Path.Direction.CW);
        canvas.clipPath(path);
        brush.setShader(new LinearGradient(0, 0, 232, 150,
                new int[] {0xff314c9b, 0xff478cac, 0xff83e6cb}, null, Shader.TileMode.CLAMP));
        canvas.drawRect(0, 0, 256, 144, brush);
        solid(0x44c6ffed);
        canvas.drawCircle(181, 54, 35, brush);
        solid(0xffdafff3);
        canvas.drawCircle(181, 54, 25, brush);
        for (int i = 0; i < 13; i++) {
            canvas.drawCircle(11 + (i * 43) % 133, 11 + (i * 27) % 41, i % 4 == 0 ? 1f : .6f, brush);
        }
        path.reset();
        path.moveTo(0, 103);
        path.cubicTo(47, 98, 66, 52, 104, 67);
        path.cubicTo(139, 77, 165, 104, 256, 64);
        path.lineTo(256, 144);
        path.lineTo(0, 144);
        solid(0xff297995);
        canvas.drawPath(path, brush);
        path.reset();
        path.moveTo(0, 122);
        path.cubicTo(93, 151, 110, 67, 256, 86);
        path.lineTo(256, 144);
        path.lineTo(0, 144);
        solid(0xff14436d);
        canvas.drawPath(path, brush);
        path.reset();
        path.moveTo(0, 85);
        path.cubicTo(103, 70, 140, 180, 256, 111);
        path.lineTo(256, 144);
        path.lineTo(0, 144);
        solid(0xff182d51);
        canvas.drawPath(path, brush);
        canvas.restore();
    }

    @Override protected void onDraw(Canvas canvas) {
        canvas.scale(getWidth() / 400f, getHeight() / 360f);
        brush.setShader(halo);
        canvas.drawRect(0, 0, 400, 360, brush);
        solid(0x204edef6);
        brush.setStyle(Paint.Style.STROKE);
        brush.setStrokeWidth(1);
        canvas.drawCircle(207, 176, 144, brush);
        canvas.drawCircle(207, 176, 171, brush);
        panel(canvas, 204, 230, 46, 22, 3, 0xff447881);
        panel(canvas, 173, 250, 108, 6, 3, 0xff90b8ba);
        panel(canvas, 91, 73, 272, 160, 12, 0xff64e7c4);
        panel(canvas, 94, 76, 266, 154, 9, 0xff11243a);
        landscape(canvas, 99, 81, 256);
        panel(canvas, 36, 174, 178, 107, 9, 0xffe6f4f6);
        panel(canvas, 39, 177, 172, 102, 7, 0xff142237);
        landscape(canvas, 45, 183, 160);
        panel(canvas, 18, 277, 214, 9, 5, 0xffd5ecf1);
        panel(canvas, 105, 277, 40, 4, 2, 0xff88a2b3);
    }
}
