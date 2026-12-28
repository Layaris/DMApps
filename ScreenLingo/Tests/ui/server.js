// Stands in for a language model on the local network, so that the tests of the interface need no
// key and cost nothing. It speaks the same format as Ollama: node Tests/ui/server.js
const http = require("node:http");

const WORDS = {
  "明日は休館日です": "Domani siamo chiusi",
  "臨時休館のお知らせ": "Avviso di chiusura straordinaria",
  "設備点検のため、1月12日は終日休館いたします。": "Per la manutenzione degli impianti, il 12 gennaio resteremo chiusi tutto il giorno.",
  "ご予約のお客様には個別にご連絡いたします。": "Contatteremo singolarmente i clienti con una prenotazione.",
  "開館時間": "Orari di apertura",
  "明日の集合場所、変わりました！": "Il punto di ritrovo di domani è cambiato!",
  "え、どこになったの？": "Ah, e dove?",
  "7時に駅の正面入口で会いましょう。": "Vediamoci alle sette all'ingresso principale della stazione.",
  "雨が降ったら中で待っててね": "Se piove, aspettami dentro",
  "了解！傘を持っていきます": "D'accordo! Porto l'ombrello",
  "The harbour was silent.": "Il porto era silenzioso.",
  "Chapter 1": "Capitolo 1",
  "Mira counted the boats twice, because one of them had not been there the evening before.": "Mira contò le barche due volte, perché una di loro la sera prima non c'era.",
  "Nobody in Grey Harbour bought a boat in winter.": "Nessuno a Porto Grigio comprava una barca d'inverno.",
  "もう帰る時間だよ": "È ora di andare a casa",
  "あと少しだけ待って": "Aspetta ancora un momento",
  "雨が降ってきたね": "Ha cominciato a piovere",
  "傘を忘れた": "Ho dimenticato l'ombrello",
  "Good morning, everyone.": "Buongiorno a tutti.",
  "The new office opens on the third of March.": "La nuova sede apre il tre marzo.",
  "Anna will book the room before Friday.": "Anna prenoterà la sala entro venerdì.",
  "Example Domain": "Dominio di esempio",
  "焼き物": "Alla griglia",
  "焼き鳥盛り合わせ": "Spiedini di pollo misti",
  "鮭の塩焼き": "Salmone alla griglia con sale",
  "ご飯・汁物": "Riso e zuppe",
  "親子丼": "Riso con pollo e uovo",
  "味噌汁": "Zuppa di miso",
};
const language = (text) => (/[\u3040-\u30ff\u4e00-\u9fff]/.test(text) ? "ja" : "en");
const translate = (text) => WORDS[text.trim()] ?? `Traduzione di: ${text.trim()}`;

const MENU = {
  l: "ja", c: "JPY", s: [
    { n: "Piatti alla griglia", i: [
      { o: "焼き鳥盛り合わせ", n: "Spiedini di pollo misti", d: "Cinque spiedini alla brace, con sale o salsa di soia dolce", p: 980, a: ["soia", "glutine"] },
      { o: "鮭の塩焼き", n: "Salmone alla griglia con sale", d: "Con daikon grattugiato e limone", p: 850, a: ["pesce"] },
    ] },
    { n: "Riso e zuppe", i: [
      { o: "親子丼", n: "Ciotola di riso con pollo e uovo", d: "Pollo e uovo cotti nel brodo, sul riso", p: 920, a: ["uova", "soia"] },
      { o: "味噌汁", n: "Zuppa di miso", d: "Con tofu e alghe", p: 180, a: ["soia"] },
    ] },
  ],
};

function structured(schema, message) {
  const keys = Object.keys(schema.properties);
  if (keys.includes("r")) {
    const items = JSON.parse(message.slice(message.indexOf("Translate:\n") + 11));
    return { l: language(items.map(({ t }) => t).join(" ")), r: items.map(({ i, t }) => ({ i, t: translate(t) })) };
  }
  if (keys.includes("s")) return MENU;
  if (keys.includes("lemma")) {
    return {
      lemma: "休館", reading: "きゅうかん", partOfSpeech: "sostantivo", meanings: ["chiusura di un museo o di una biblioteca"],
      note: "Si usa solo per gli edifici aperti al pubblico.", example: { source: "月曜日は休館です。", target: "Il lunedì è chiuso." },
    };
  }
  if (keys.includes("points")) {
    return { title: "Chiusura del 12 gennaio", points: ["Il 12 gennaio l'edificio resta chiuso tutto il giorno.", "Chi ha prenotato riceverà un avviso."] };
  }
  return { terms: [{ s: "Mira", t: "Mira" }, { s: "Grey Harbour", t: "Porto Grigio" }] };
}

http.createServer((request, response) => {
  let body = "";
  request.on("data", (part) => { body += part; });
  request.on("end", () => {
    const { messages, response_format: format, stream } = JSON.parse(body || "{}");
    const content = messages.at(-1).content;
    const message = typeof content === "string" ? content : content.find((part) => part.type === "text").text;
    const text = format ? JSON.stringify(structured(format.json_schema.schema, message))
      : "L'incontro riguardava l'apertura della nuova sede.\n\n- **Data:** 3 marzo [00:04]\n- **Da fare:** Anna prenota la sala entro venerdì";
    const usage = { prompt_tokens: 200, completion_tokens: 60 };
    if (stream) {
      response.writeHead(200, { "content-type": "text/event-stream" });
      for (const word of text.split(/(?<= )/)) response.write(`data: ${JSON.stringify({ choices: [{ delta: { content: word } }] })}\n\n`);
      response.end(`data: ${JSON.stringify({ choices: [{ delta: {}, finish_reason: "stop" }], usage })}\n\ndata: [DONE]\n\n`);
    } else {
      response.writeHead(200, { "content-type": "application/json" });
      response.end(JSON.stringify({ choices: [{ message: { content: text }, finish_reason: "stop" }], usage }));
    }
  });
}).listen(8099, () => console.log("Listening on 8099"));
