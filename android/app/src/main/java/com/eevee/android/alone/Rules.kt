package com.eevee.android.alone

import java.net.InetAddress
import java.net.URI
import java.net.URLDecoder
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

object Rules {
    sealed interface Verdict {
        data object Go : Verdict
        data class Ask(val label: String) : Verdict
        data class No(val why: String) : Verdict
    }

    data class Thing(
        val kind: String = "", val label: String = "", val words: String = "", val raw: String = "", val to: String = "", val submits: Boolean = false, val post: Boolean = false,
        val form: Boolean = false, val search: Boolean = false, val secret: Boolean = false, val locked: Boolean = false, val found: Boolean = false,
    )

    private val HOMES = listOf("fritz.box", "routerlogin.net", "routerlogin.com", "tplinkwifi.net", "tplinklogin.net", "mywifiext.net", "asusrouter.com", "orbilogin.com", "nip.io", "sslip.io", "localtest.me", "lvh.me")
    private val INNER = listOf(".local", ".localhost", ".localdomain", ".internal", ".intranet", ".lan", ".home", ".corp", ".private", ".arpa", ".test", ".invalid") + HOMES.map { ".$it" }

    private fun uri(text: String): URI? = runCatching { URI(text) }.getOrNull()
    private fun https(address: String) = if ("://" in address) address else "https://$address"

    fun openable(address: String): Boolean {
        val at = uri(address) ?: uri(address.replace("|", "%7C").replace("{", "%7B").replace("}", "%7D").replace("\\", "%5C").replace("^", "%5E").replace("`", "%60").replace("[", "%5B").replace("]", "%5D").replace("\"", "%22").replace(" ", "%20")) ?: return false
        if (at.scheme?.lowercase() !in setOf("http", "https") || at.rawUserInfo != null) return false
        val host = (at.host ?: return false).lowercase().trimEnd('.')
        if (host.isEmpty() || host.startsWith("[") || ':' in host || '.' !in host) return false
        if (INNER.any { ".$host".endsWith(it) }) return false
        val last = host.split('.').last()
        val numbers = host.all { it in '0'..'9' || it == '.' || it == 'x' || it in 'a'..'f' } && (last.all { it in '0'..'9' } || last.startsWith("0x"))
        if (!numbers) return true
        val p = host.split('.').map { it.toIntOrNull()?.takeIf { n -> n in 0..255 } ?: return false }
        return p.size == 4 && !inside(ByteArray(4) { p[it].toByte() })
    }

    fun inside(raw: ByteArray): Boolean {
        val b = raw.map { it.toInt() and 0xff }
        if (b.size == 16) {
            if (b.take(10).all { it == 0 } && b[10] == b[11] && b[10] in setOf(0, 0xff)) return b[10] == 0 && b.subList(12, 15).all { it == 0 } || inside(raw.copyOfRange(12, 16))
            if (b.take(4) == listOf(0, 0x64, 0xff, 0x9b)) return inside(raw.copyOfRange(12, 16))
            if (b[0] == 0x20 && b[1] == 0x02) return inside(raw.copyOfRange(2, 6))
            return b[0] and 0xfe == 0xfc || b[0] == 0xfe && (b[1] and 0xc0 == 0x80 || b[1] and 0xc0 == 0xc0) || b[0] == 0xff
        }
        if (b.size != 4) return true
        return b[0] == 0 || b[0] == 10 || b[0] == 127 || b[0] >= 224 || b[0] == 169 && b[1] == 254 || b[0] == 172 && b[1] in 16..31 || b[0] == 192 && b[1] == 168 || b[0] == 100 && b[1] in 64..127
    }

    suspend fun leadsInside(host: String): Boolean = withContext(Dispatchers.IO) { runCatching { InetAddress.getAllByName(host).any { inside(it.address) } }.getOrDefault(false) }

    private const val ENDING = "deactivate|close (your |my |the |this )?account|revoke|leave (the |this )?(group|team|channel|chat|server|organi[sz]ation)|unfriend|terminate|end (your |my |the )?(subscription|membership|plan|trial|session)|destroy|disconnect|ban|kick"
    private val LOOSE = setOf(RegexOption.IGNORE_CASE)
    private const val EDGE = "(?<![\\p{L}\\p{N}_])"
    private const val STOP = "(?![\\p{L}\\p{N}_])"
    private val SENDS = Regex("$EDGE(reply|comment|follow|unfollow|proceed|bid|get it now|upgrade|join|rsvp|vote|apply|claim|start (your |my |the )?(free )?trial|pledge|tip|invite|enrol|enroll|register|renew|redeem|hire|rent|like|repost|place|$ENDING)$STOP|^\\W*yes$STOP", LOOSE)
    private val ABROAD = Regex("$EDGE(kauf\\p{L}*|bestell\\p{L}*|bezahl\\p{L}*|absenden|senden|lösch\\p{L}*|kündig\\p{L}*|abonn\\p{L}+|bestätig\\p{L}*|buchen|comprar?|pagar?|enviar|publicar|eliminar|borrar|confirmar|suscrib\\p{L}+|reservar|achet\\p{L}+|payer|envoyer|publier|supprimer|commander|réserver|acquist\\p{L}+|pagare|invia|cancella|cancellare|prenota|excluir|apagar|finalizar|kopen|betalen|versturen|verwijderen)$STOP|खरीद|भुगतान|भेज|हटा|வாங்|செலுத்|அனுப்|நீக்|購入|注文|送信|削除|购买|支付|发送|删除|구매|결제|보내기|삭제|купить|оплат|отправ|удал|شراء|دفع|إرسال|حذف", LOOSE)
    private val LINKED = Regex("$EDGE(follow|unfollow|bid|upgrade|renew|redeem|claim|vote|rsvp|$ENDING)$STOP", LOOSE)
    private val PERSONAL = Regex("$EDGE(your|my|account|now|here|today)$STOP", LOOSE)
    private val ACTS = Regex("[/?&=](buy|order|checkout|pay|payment|purchase|delete|remove|unsubscribe|confirm|logout|signout|cancel|subscribe|transfer)(?=[/?&=]|$)", LOOSE)
    private val ONWARD = Regex("$EDGE(continue|next|go|go on|finish|done|ok|okay|yes|save|start|create|add|update|change)$STOP", LOOSE)
    private val SERIOUS = Regex("$EDGE(send|submit|post|publish|share|buy|pay|purchase|order|checkout|check out|subscribe|book|reserve|confirm|delete|remove|erase|trash|bin|discard|empty|sign|transfer|donate|accept|agree|allow|install|uninstall|reset|log ?out|sign ?out|unsubscribe|block|report|call|dial|tweet|forward|withdraw|deposit|approve|authori[sz]e|merge|deploy|clear|don.?t save|replace|overwrite|quit)$STOP", LOOSE)
    private val CAMEL = Regex("([a-z])([A-Z])")
    private val KNOWN = ("about above accept account ad add address adult advanced after again age agree all allow amount an and any app apply archive are area arrival article as ask at attach auto available away back bag bar before begin best between big bill black blog blue book both bottom box brand browse business but buy by calendar call camera can cancel card care cart category center change chart chat cheap check checkout child choose city clear click close code collapse collection color colour come comment company compare complete confirm contact continue copy cost country coupon create current customer daily dark data date day days deal default delete delivery departure description desktop detail details device dialog digital direct directions discount dismiss display distance done down download draft edit email empty end english enter error event every everything expand explore export extra family faq fast favorite features feed feedback file files fill filter filters find finish first flight flights flexible font food footer for form forward free from full gallery games general get gift give go good got grid group guest guests guide header height help hidden hide high highest history home hotel hotels hour hours how if image images import in index info information input insert inside international is it item items join keep key kids language large last later latest learn left less light like limit line link links list live load loading local location log login long low lower lowest mail main make man manage many map maps mark maximum me media medium men menu message messages minimum minus minutes miss mode model month months more most move movies multiple music my name navigation near new newest news next night nights no none not note notes notification notifications now number of off offer offers ok okay old on once one online only open option options or order orders other our out over overview own page pages part password past pause payment people per phone photo photos pick picture pin place plan play please plus policy popular post preferences preview previous price prices print privacy product products profile programme project public quantity question questions quick range rate rating read ready recent recommended red refresh refund related relevance reload remove reply report request reset resize result results return returns review reviews right room rooms round save schedule screen scroll search season seat seats section see select selected sell send sent service services set settings share shipping shop short show sidebar sign simple single site size skip slide small snooze software sold some sort sound source space sports stars start state status stay step stop store stories story style subject submit summary support switch system tab table tag tags take tap team terms text the theme there these this tickets time times title to today toggle tomorrow tool tools top topic topics total track traffic travel trip try turn tv type under undo unit until up update upload upper us use used user video videos view volume want watch way we weather website week weeks weight welcome what when where which white who width will window with without women word words work world write year years yes you your zip zoom").split(' ').toSet()

    fun familiar(text: String): Boolean {
        val words = text.split(Regex("\\P{L}+")).filter { it.length > 1 }
        return words.isEmpty() || words.take(12).any { it.lowercase() in KNOWN }
    }

    fun serious(label: String) = SERIOUS.containsMatchIn(label.replace(CAMEL, "$1 $2").replace('_', ' ').replace('-', ' '))

    fun click(t: Thing): Verdict {
        if (t.kind == "gone") return Verdict.No("That isn’t on the page any more. Read the page again.")
        if (t.secret && (t.submits || t.kind == "button")) return Verdict.No("This form has a password or card in it, so only the user can send it. Use hand_over.")
        val words = t.words.ifEmpty { t.label }
        val name = t.label.ifEmpty { "a button without a name" }
        if (t.kind == "link" && t.found) return Verdict.Go
        fun Regex.on(s: String) = containsMatchIn(s)
        if (t.kind == "link" && t.to.isNotEmpty()) {
            val said = t.label.split(' ').filter(String::isNotEmpty)
            val long = said.size > 7
            val asks = !long && (ABROAD.on(words) || LINKED.on(words) || ACTS.on(t.to) && (ONWARD.on(words) || PERSONAL.on(words))) ||
                serious(if (long) said.take(3).joinToString(" ") else words) || long && (ACTS.on(t.to) || serious(words) && PERSONAL.on(words))
            return if (asks) Verdict.Ask(name) else Verdict.Go
        }
        if (serious(words) || SENDS.on(words) || ABROAD.on(words)) return Verdict.Ask(name)
        if (t.submits && (t.post || !t.search)) return Verdict.Ask(t.label.ifEmpty { "Send this form" })
        if (t.kind in setOf("check", "list", "box", "link")) return Verdict.Go
        if (t.label.isEmpty() || t.form && !t.search && ONWARD.on(words) || !familiar(words)) return Verdict.Ask(name)
        return Verdict.Go
    }

    fun fill(t: Thing, enter: Boolean): Verdict = when {
        t.kind == "gone" -> Verdict.No("That isn’t on the page any more. Read the page again.")
        t.secret -> Verdict.No("Only the user types passwords, codes and card details. Use hand_over.")
        t.kind != "box" -> Verdict.No("Nothing can be typed there.")
        enter && t.locked -> Verdict.No("Return would send a form with a password or card in it, so only the user can. Use hand_over.")
        !enter || t.search && !t.post -> Verdict.Go
        else -> Verdict.Ask("Return in ${if (t.label.isEmpty()) "this box" else "“${t.label}”"}")
    }

    fun thing(d: Doc?): Thing = if (d == null) Thing("gone") else Thing(
        d.text("kind"), d.text("label"), d.text("words"), d.text("raw"), d.text("to"), d.yes("submits"), d.yes("post"), d.yes("form"), d.yes("search"), d.yes("secret"), d.yes("locked"), d.yes("found"),
    )

    fun host(address: String): String = https(address).let { a -> uri(a.substringBefore("://") + "://" + a.substringAfter("://").takeWhile { it !in "/?#\\" })?.host }.orEmpty().lowercase().removePrefix("www.")

    private val FRONT = Regex("^https?://(www\\.)?", RegexOption.IGNORE_CASE)
    fun same(address: String): String = address.trim().replace(FRONT, "").trimEnd('/').substringBefore('#')

    private val FOUND = Regex("(?:https?://)?(?:[a-z0-9-]{1,63}\\.){1,12}[a-z]{2,24}(?::\\d{1,5})?(?:/[^\\s\"'<>]*)?", RegexOption.IGNORE_CASE)
    fun found(text: String): Set<String> = FOUND.findAll(text).map { same(it.value.trimEnd('.', ',', ';', ':', '!', '?', ')', ']', '*', '`')) }.toSet()

    private val SHARED = listOf("github.io", "gitlab.io", "blogspot.com", "wordpress.com", "pages.dev", "workers.dev", "vercel.app", "netlify.app", "web.app", "firebaseapp.com", "herokuapp.com", "onrender.com", "appspot.com", "cloudfront.net", "amazonaws.com", "azurewebsites.net", "glitch.me", "notion.site", "wixsite.com", "weebly.com", "tumblr.com", "substack.com", "myshopify.com", "ngrok.io", "ngrok-free.app", "surge.sh", "fly.dev", "repl.co", "replit.app", "translate.goog")
    private val SECOND = setOf("co", "com", "org", "net", "gov", "ac", "edu", "gen", "nic")
    private val PARTS = setOf("account", "accounts", "app", "apps", "blog", "book", "business", "calendar", "chat", "classroom", "community", "contacts", "developer", "developers", "docs", "drive", "earth", "finance", "forum", "help", "home", "login", "mail", "maps", "meet", "mobile", "music", "my", "myaccount", "news", "open", "photos", "play", "portal", "scholar", "secure", "sheets", "shop", "slides", "store", "studio", "support", "translate", "travel", "tv", "video", "web", "wiki", "workspace")
    private fun ordinary(c: Char) = c in 'a'..'z' || c in 'A'..'Z' || c in '0'..'9'

    fun site(of: String): String {
        val name = of.lowercase()
        if (SHARED.any(name::endsWith)) return name.filter(::ordinary)
        val parts = name.removePrefix("www.").split('.').filter(String::isNotEmpty)
        return if (parts.size > 2 && parts[parts.size - 2] in SECOND) parts[parts.size - 3] else if (parts.size > 1) parts[parts.size - 2] else ""
    }

    fun names(host: String, said: String): Boolean {
        val whole = host.lowercase().removeSuffix(".").removePrefix("www.")
        val site = site(whole)
        if (site.length <= 2) return false
        val labels = whole.split('.').filter(String::isNotEmpty)
        val front = if (SHARED.any(whole::endsWith)) emptyList() else labels.take(maxOf(0, labels.lastIndexOf(site)))
        if (front.size >= 2 || front.any { it.length > 3 && it !in PARTS }) return false
        val words = said.lowercase().split(Regex("[^a-z0-9]+")).filter(String::isNotEmpty)
        val wanted = site.replace("-", "")
        return words.indices.any { i -> (1..5).any { i + it <= words.size && words.subList(i, i + it).joinToString("") == wanted } }
    }

    fun mayOpen(address: String, known: Set<String>, said: String): Boolean {
        val whole = https(address)
        val at = uri(whole) ?: uri(whole.replace(Regex("[^\\x21-\\x7e]"), "-")) ?: return false
        if (at.scheme?.lowercase() !in setOf("http", "https") || at.host.isNullOrEmpty() || at.rawUserInfo != null || at.port != -1 || at.rawAuthority.contains(':')) return false
        if (same(address) in known) return true
        return at.rawPath.orEmpty() in setOf("", "/") && at.rawQuery.isNullOrEmpty() && names(at.host, said)
    }

    fun unescaped(address: String): String = runCatching { URLDecoder.decode(address, "UTF-8") }.getOrDefault(address.replace('+', ' ')).lowercase()
}
