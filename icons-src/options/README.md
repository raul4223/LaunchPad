# Logos alternativas

Fontes fornecidas pelo usuário em Downloads (originais preservados):
- Ícones Launchpad em Modo Claro e Escuro.png
- Ícone Roxo com Grade de Aplicativos.png

Recortes por image_gen (built-in), transparência solicitada. Prompt base: "Background extraction for an existing macOS app icon asset. Extract ONLY the LEFT light silver icon / ONLY the RIGHT dark charcoal icon / the purple icon from the supplied image onto true transparent background. Keep its original artwork exactly: same colors, nine tiles, proportions, highlights, surface and rounded silhouette. Do not redesign or add anything. Remove the surrounding white backdrop and cast shadow outside the icon. Center the isolated icon in a square canvas with equal margins of approximately 10% on every side, icon occupying 80% of the canvas width and height. No text. One icon only."

A clara recebeu uma iteração para limpar a silhueta. `scripts/make-logo-options.sh` normaliza os três recortes no padrão de ícone do projeto (canvas 1024, símbolo 824, máscara geométrica). Saídas: `Resources/LogoColorLight.png`, `Resources/LogoColorDark.png`, `Resources/LogoPurple.png`.
