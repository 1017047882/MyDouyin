package dev.margbug.mydouyin.tv.player

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import androidx.media3.common.util.UnstableApi
import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.junit.Assert.assertEquals
import org.junit.Test

@OptIn(UnstableApi::class)
class LoudnessAndDefaultSpeedTest {
    @Test
    fun pcm16AttenuatesBoostsAndBypassesWithoutReconfiguring() {
        val processor = LoudnessAudioProcessor()
        processor.configure(AudioFormat(48_000, 1, C.ENCODING_PCM_16BIT))
        processor.flush()
        fun samples(gain: Float, vararg values: Int): List<Int> {
            processor.targetGain = gain
            val input = ByteBuffer.allocateDirect(values.size * 2).order(ByteOrder.nativeOrder())
            for (value in values) input.putShort(value.toShort())
            input.flip()
            processor.queueInput(input)
            val output = processor.output
            return List(output.remaining() / 2) { output.short.toInt() }
        }
        assertEquals(listOf(6000, -6000), samples(0.5f, 12000, -12000))
        assertEquals(listOf(24000, -24000), samples(2f, 12000, -12000))
        assertEquals(listOf(29984, -29984, 32393, -32393), samples(2f, 15000, -15000, 32767, -32768))
        assertEquals(listOf(32767, -32768), samples(1.005f, 32767, -32768))
    }

    @Test
    fun floatPcmLimitsPeaksAtMaximumBoost() {
        val processor = LoudnessAudioProcessor()
        processor.configure(AudioFormat(48_000, 2, C.ENCODING_PCM_FLOAT))
        processor.flush()
        processor.targetGain = 2.81838f
        val input = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        input.putFloat(0.1f).putFloat(-1f).flip()
        processor.queueInput(input)
        val output = processor.output
        assertEquals(0.281838f, output.float, 0.00001f)
        assertEquals(-0.98855f, output.float, 0.00001f)
    }
}
