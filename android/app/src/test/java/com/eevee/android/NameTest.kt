package com.eevee.android

import com.eevee.android.sound.WakeWord
import com.eevee.android.sound.WakeWord.Call
import org.junit.Assert.assertEquals
import org.junit.Test

class NameTest {
    private fun all(call: Call, vararg texts: String) = texts.forEach { assertEquals(it, call, WakeWord.hears(it)) }

    @Test fun theNameWakesItOnlyWhenItIsCalled() {
        all(Call.Yes, "Eevee", "Hey Eevee, what's up", "eevee play music", "EEVEE.", "Hey Evie", "ee vee", "Evie, remind me to call", "so evie what's up", "what's the weather today evie", "thanks evie", "ee vee open notes", "can you evie play it")
        all(Call.Maybe, "Hey Ivy", "okay TV, play music", "Hi, Eve", "EV play some music", "A V, close the tab", "I've what is the weather", "Hey, PV stop", "yesterday I had dinner with Evie and her brother", "we went to see a film with evie", "hey remind me to call", "hey v what is it")
        all(Call.No, "TV and dinner", "a heavy box", "every evening", "Stevie sings", "", "Ivy grows here", "turn off the TV", "hey there", "New Year's eve", "EV charging stations", "I've played it", "the AV club", "I have to go", "if we play it", "so I've stopped", "hey how are you", "hey what's that", "we open the shop")
        assertEquals(Call.Yes, WakeWord.judge(listOf("Hey Eevee", "heavy")))
        assertEquals(Call.Maybe, WakeWord.judge(listOf("heavy", "Eevee")))
        assertEquals(Call.No, WakeWord.judge(listOf("heavy rain", "every rain")))
        assertEquals(Call.No, WakeWord.judge(emptyList()))
    }
}
