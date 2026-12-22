# About Aman

Aman turns a photo archive into a searchable source of knowledge and, ultimately, a foundation for written work. It connects the images already organized in Apple Photos to their recognized text, summaries, cited findings, and documents—so that material captured over time can be explored and assembled into something useful. Aman complements Photos rather than replacing it: imported images stay in the Photos library.

## From photos to a browsable archive

Choose a Photos folder to import its albums and images. Aman recognizes text on-device and indexes it alongside each image's album position and folder-and-album location. It keeps the index locally; it does not copy or alter the original photos. Items can then be summarized and analyzed for people, places, things, events, concepts, and organizations. Folder summaries bring the items in a folder together.

## Browse and search

**Browse** lists the archive's albums. Select an album to see its summary and items in order, then select an item to inspect its image, recognized text, or summary. Filter the album list by prefix or search the archive, with matching text highlighted on the item preview.

There are two simple tools for the user to annotate images. One: right-click an image to add a quick annotation making it easy to return to that image for further research. Two: attach a longer research note interpreting the image, that can be included in your output Product.

**Seek and Ask** searches recognized text across the indexed archive. Seek shows matching items and text snippets; Ask uses those matches to answer a question and cites the items it draws on. The cited items remain available to inspect, keeping an answer connected to its source images and archive locations.

## Build a knowledge base

The **Knowledge Base** groups detected entities into browsable entries, including people, places, things, events, concepts, and organizations. Each entry links back to the items where it appears, so you can move from a topic to its citations and scanned images. Aman can also generate a sourced narrative of facts for an entry, with citations, and cache it for later use.

## Carry findings forward with cards

Content cards make research reusable across the app. A card can capture an item, a search result, an answer, or a knowledge-base entry, together with its context and source citations. Park a card for later or drag it into a **Product**; pasted text and images can join the same workflow. Cards preserve provenance as material moves from discovery into a draft.

## Shape a product and export it

**Product** is a lightweight workspace for turning research notes and saved cards into a document. Arrange them in order, add sections and chapters, edit their titles and abstracts, and preview the result as consolidated Markdown. Citation placement and detail can be adjusted as the document takes shape.

Export creates a MyST book project containing the Markdown, project configuration, and any embedded pasted images. Optionally include a BibTeX bibliography. Note that Aman is not intended for print-ready output, only for collection of research material into a common format (Markdown) from which you can use other tools like MyST or pandoc to create LaTeX, Word and PDF materials.

**Overview** brings the workflow into view with counts for indexed Photos folders, archive folders, images, summaries, knowledge entries, and saved products, as well as controls to start analysis or rebuild the knowledge base.

## Language models and privacy

Ollama provides the language-model service for page and album summaries, knowledge extraction, question answering, sourced facts, and suggested document abstracts. Aman prefers `deepseek-v4.1-flash:cloud` when available; otherwise, it can use an installed local Ollama model. With a local model, analysis stays on the Mac. DeepSeek is a cloud model, so using it sends OCR text to its remote host; choose a local model when keeping analysis on-device is important.

## Credits

**Ideation:** Peter James Ward and GitHub Copilot

**Coding and implementation:** GitHub Copilot
