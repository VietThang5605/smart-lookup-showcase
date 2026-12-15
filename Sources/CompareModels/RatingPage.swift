import Foundation

/// A page that works without a connection. The models are named only after everything is rated.
func ratingPage(for outcomes: [Outcome]) throws -> String {
    // In the order of the set, with the answers to each sentence in their own random order.
    let groups = Case.all.compactMap { item -> [Outcome]? in
        let answers = outcomes.filter { $0.sentence == item.sentence && $0.failure == nil }
        return answers.isEmpty ? nil : answers.shuffled()
    }
    // "<" could end the script element early.
    let data = String(decoding: try JSONEncoder().encode(groups), as: UTF8.self).replacingOccurrences(of: "<", with: "\\u003c")
    return """
        <!doctype html>
        <html lang="en">
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width">
        <title>Rate the explanations</title>
        <style>
        :root { color-scheme: light dark; font: 16px/1.5 system-ui; }
        body { max-width: 44rem; margin: 2rem auto; padding: 0 1rem; }
        section { margin: 2rem 0; }
        fieldset { border: 1px solid #8886; border-radius: 8px; margin: .6rem 0; }
        label { margin-right: .9rem; }
        small { opacity: .7; }
        table { border-collapse: collapse; } td, th { padding: .3rem .8rem; border-bottom: 1px solid #8886; text-align: left; }
        </style>
        <h1>Rate the explanations</h1>
        <p>1 is wrong or confusing, 5 is clear and exactly right for this sentence. The order is random for each sentence.</p>
        <main></main>
        <p><button id="show" disabled>Show the models</button> <span id="left"></span></p>
        <div id="result"></div>
        <script>
        const groups = \(data);
        const ratings = new Map(), total = groups.flat().length;
        // Survives closing the page. The path has the time of the comparison in it.
        const saved = JSON.parse(localStorage.getItem(location.pathname) ?? "{}");
        const add = (parent, tag, text) => { const e = parent.appendChild(document.createElement(tag)); if (text) e.textContent = text; return e; };
        const count = () => {
          document.getElementById("left").textContent = `${ratings.size} of ${total} rated`;
          document.getElementById("show").disabled = ratings.size < total;
        };
        groups.forEach((answers, g) => {
          const section = add(document.querySelector("main"), "section");
          add(section, "h3", `${g + 1}. ${answers[0].selection}`);
          add(section, "p", answers[0].sentence);
          answers.forEach((answer, a) => {
            const box = add(section, "fieldset");
            add(box, "strong", answer.expression);
            add(box, "small", ` ${answer.partOfSpeech} /${answer.ipa}/`);
            add(box, "p", answer.explanation);
            for (let n = 1; n <= 5; n++) {
              const label = add(box, "label"), input = add(label, "input");
              input.type = "radio"; input.name = `${g}-${a}`;
              if (saved[input.name] === n) { input.checked = true; ratings.set(answer, n); }
              input.onchange = () => {
                ratings.set(answer, n); saved[input.name] = n;
                localStorage.setItem(location.pathname, JSON.stringify(saved));
                count();
              };
              label.append(` ${n}`);
            }
          });
        });
        count();
        document.getElementById("show").onclick = () => {
          const result = document.getElementById("result"), models = {};
          result.replaceChildren();
          for (const [answer, n] of ratings) (models[answer.model] ??= []).push(n);
          const table = add(result, "table"), head = add(table, "tr");
          ["Model", "Average", "Rated 1 or 2"].forEach(t => add(head, "th", t));
          Object.entries(models).map(([m, r]) => [m, r.reduce((a, b) => a + b) / r.length, r.filter(n => n < 3).length])
            .sort((a, b) => b[1] - a[1])
            .forEach(([m, average, low]) => { const row = add(table, "tr"); [m, average.toFixed(2), String(low)].forEach(t => add(row, "td", t)); });
        };
        </script>
        </html>
        """
}
