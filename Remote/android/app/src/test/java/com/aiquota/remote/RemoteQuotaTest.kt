package com.aiquota.remote

import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Test

class RemoteQuotaTest {
    private val reading = RemoteQuotaCard(
        id = "codex", title = "Codex", badge = "PLUS", updatedAt = 1_800_000_000L,
        rows = listOf(RemoteQuotaRow("每週已用", "12.5%", 12.5, "重置 12/20 16:00")),
        footnote = "Token · 今日 7", trend = listOf(0.0, 2.0, 7.0),
    )
    private val denied = RemoteQuotaCard("codex", "Codex", status = "權限不足，請前往 Mac 取得權限")

    @Test fun decodesSwiftQuotaEnvelopeWithOptionalFieldsOmitted() {
        val payload = Json.decodeFromString(MacInboundPayload.serializer(), """
            {"kind":"quota","quota":{"updatedAt":1800000010,"cards":[
              {"id":"codex","title":"Codex","badge":"PLUS","updatedAt":1800000000,"status":"",
               "rows":[{"label":"每週已用","value":"12.5%","percent":12.5,"detail":"重置 12/20 16:00"}],
               "footnote":"Token · 今日 7","trend":[0,2,7]},
              {"id":"tokens","title":"Token 總覽","badge":"","status":"",
               "rows":[{"label":"近 7 天合計","value":"9","detail":""}],"footnote":"","trend":[]}
            ]}}
        """)
        assertEquals("quota", payload.kind)
        val totals = RemoteQuotaCard("tokens", "Token 總覽", rows = listOf(RemoteQuotaRow("近 7 天合計", "9")))
        assertEquals(RemoteQuotaSnapshot(1_800_000_010L, listOf(reading, totals)), payload.quota?.redacted())
    }

    @Test fun revokedPermissionRemovesAllOldReadingsBeforeCaching() {
        val revoked = reading.copy(
            status = "權限不足",
            stats = listOf(RemoteQuotaRow("今日 Token", "7")),
            models = listOf(RemoteQuotaRow("gpt-5.4", "9", 100.0)),
        )
        val snapshot = RemoteQuotaSnapshot(8L, listOf(revoked)).redacted()
        val cached = Json.encodeToString(RemoteQuotaSnapshot.serializer(), snapshot)
        assertEquals(RemoteQuotaSnapshot(8L, listOf(denied)), Json.decodeFromString(RemoteQuotaSnapshot.serializer(), cached))
    }

    @Test fun duplicateReadingsCannotOverrideDenialInEitherOrder() {
        val other = RemoteQuotaCard("grok", "Grok Bot", status = "尚無紀錄")
        for (cards in listOf(listOf(reading, other, denied), listOf(denied, other, reading))) {
            assertEquals(listOf(denied, other), RemoteQuotaSnapshot(9L, cards).redacted().cards)
        }
    }

    @Test fun correctsMeasuredVivoWidgetSizesOnlyOnVivo() {
        val measured = mapOf(
            (128 to 155) to (121 to 121),
            (200 to 155) to (195 to 121),
            (272 to 155) to (269 to 121),
            (272 to 327) to (269 to 269),
        )
        for ((size, expected) in measured) {
            assertEquals(expected, widgetSizeDp(size.first, size.second, vivo = true))
            assertEquals(size, widgetSizeDp(size.first, size.second, vivo = false))
        }
    }

    @Test fun preservesWidgetSizesOnOtherGrids() {
        for ((width, height) in listOf(164 to 164, 344 to 326, 300 to 155, 272 to 250)) {
            assertEquals(width to height, widgetSizeDp(width, height, vivo = true))
        }
    }
}
