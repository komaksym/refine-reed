import {
  $createParagraphNode,
  $createRangeSelection,
  $createTextNode,
  $getRoot,
  $getSelection,
  $isElementNode,
  $isRangeSelection,
  $isTextNode,
  $selectAll,
  $setSelection,
  COMMAND_PRIORITY_HIGH,
  DecoratorNode,
  DELETE_CHARACTER_COMMAND,
  KEY_BACKSPACE_COMMAND,
  KEY_DELETE_COMMAND,
  PASTE_COMMAND,
  createEditor,
} from "lexical";
import { AutoLinkNode, LinkNode, $createLinkNode, $isLinkNode } from "@lexical/link";
import { registerRichText } from "@lexical/rich-text";
import { createEmptyHistoryState, registerHistory } from "@lexical/history";

class PillNode extends DecoratorNode {
  __label;

  static getType() {
    return "pill";
  }

  static clone(node) {
    return new PillNode(node.__label, node.__key);
  }

  constructor(label, key) {
    super(key);
    this.__label = String(label || "");
  }

  static importJSON(serialized) {
    return new PillNode(serialized.label);
  }

  exportJSON() {
    return {
      ...super.exportJSON(),
      type: "pill",
      version: 1,
      label: this.__label,
    };
  }

  createDOM() {
    const span = document.createElement("span");
    span.className = "lexical-pill";
    span.setAttribute("contenteditable", "false");
    span.setAttribute("data-pill", this.__label);
    span.textContent = this.__label;
    return span;
  }

  updateDOM() {
    return false;
  }

  isInline() {
    return true;
  }

  isIsolated() {
    return true;
  }

  getTextContent() {
    return this.__label;
  }

  decorate() {
    return null;
  }
}

const editorEl = document.getElementById("editor");
const editor = createEditor({
  namespace: "ElectronLexicalAXFixture",
  nodes: [LinkNode, AutoLinkNode, PillNode],
  onError(error) {
    console.error("Lexical error:", error);
  },
});

editor.setRootElement(editorEl);
registerRichText(editor);
registerHistory(editor, createEmptyHistoryState(), 300);

const events = {
  pasteCount: 0,
  deleteCount: 0,
  lastPaste: "",
  pasteHistory: [],
  deleteEvents: [],
  inputEvents: [],
};

editorEl.addEventListener("paste", (event) => {
  const plain = event.clipboardData ? event.clipboardData.getData("text/plain") : "";
  events.pasteCount += 1;
  events.lastPaste = plain;
  events.pasteHistory.push(plain);
});

editorEl.addEventListener("beforeinput", (event) => {
  const inputType = event.inputType || "";
  events.inputEvents.push({ type: inputType, data: event.data || "" });
  if (inputType.startsWith("delete")) {
    events.deleteCount += 1;
    events.deleteEvents.push(inputType);
  }
});

editor.registerCommand(
  PASTE_COMMAND,
  (event) => {
    // Observe only; return false so Lexical's real paste handler executes.
    const text =
      event && "clipboardData" in event && event.clipboardData
        ? event.clipboardData.getData("text/plain")
        : "";
    events.inputEvents.push({ type: "lexical-paste-command", data: text });
    return false;
  },
  COMMAND_PRIORITY_HIGH
);

for (const [cmd, name] of [
  [DELETE_CHARACTER_COMMAND, "lexical-delete-character"],
  [KEY_DELETE_COMMAND, "lexical-key-delete"],
  [KEY_BACKSPACE_COMMAND, "lexical-key-backspace"],
]) {
  editor.registerCommand(
    cmd,
    () => {
      events.deleteEvents.push(name);
      return false;
    },
    COMMAND_PRIORITY_HIGH
  );
}

function collectStructure(node, links, pills) {
  if ($isLinkNode(node)) {
    links.push({ url: node.getURL(), text: node.getTextContent() });
  } else if (node instanceof PillNode) {
    pills.push({ label: node.__label });
  }
  if ($isElementNode(node)) {
    for (const child of node.getChildren()) {
      collectStructure(child, links, pills);
    }
  }
}

function computeSelectionOffsets() {
  const root = $getRoot();
  const fullText = root.getTextContent();
  const selection = $getSelection();
  if (!$isRangeSelection(selection)) {
    return [fullText.length, 0];
  }
  const pointToOffset = (point) => {
    const key = point.key;
    const offset = point.offset;
    let total = 0;
    let found = false;

    const visit = (node) => {
      if (found) return;
      if (node.getKey() === key) {
        if ($isTextNode(node)) {
          total += Math.min(offset, node.getTextContentSize());
        } else if ($isElementNode(node)) {
          const children = node.getChildren();
          const limit = Math.min(offset, children.length);
          for (let i = 0; i < limit; i++) {
            total += children[i].getTextContentSize();
            if (i + 1 < limit && !$isTextNode(children[i]) && node === root) {
              total += 2;
            }
          }
          if (limit > 0 && limit < children.length && node === root) {
            total += 2;
          }
        }
        found = true;
        return;
      }
      if ($isElementNode(node)) {
        const children = node.getChildren();
        for (let i = 0; i < children.length; i++) {
          visit(children[i]);
          if (found) return;
          if (node === root && i + 1 < children.length) {
            total += 2;
          }
        }
      } else {
        total += node.getTextContentSize();
      }
    };

    visit(root);
    return found ? Math.min(total, fullText.length) : fullText.length;
  };

  const a = pointToOffset(selection.anchor);
  const b = pointToOffset(selection.focus);
  const start = Math.min(a, b);
  const end = Math.max(a, b);
  return [start, end - start];
}

function resetEvents() {
  events.pasteCount = 0;
  events.deleteCount = 0;
  events.lastPaste = "";
  events.pasteHistory = [];
  events.deleteEvents = [];
  events.inputEvents = [];
}

function makeParagraph(text) {
  const p = $createParagraphNode();
  if (text && text.length > 0) {
    p.append($createTextNode(text));
  }
  return p;
}

function focusEnd() {
  editorEl.focus();
  editor.update(() => {
    const root = $getRoot();
    const last = root.getLastChild();
    if (last && $isElementNode(last)) {
      last.selectEnd();
    } else {
      root.selectEnd();
    }
  });
}

function loadScenario(name, selectMode) {
  resetEvents();
  editor.update(
    () => {
      const root = $getRoot();
      root.clear();
      if (name === "plain_multi_paragraph") {
        root.append(makeParagraph("First pargraph has a tpyo. Second sentnce also needs fixing."));
        root.append(makeParagraph(""));
        root.append(
          makeParagraph(
            "See https://example.com/search?q=lexical+ax&lang=en&page=2 for mor details."
          )
        );
        root.append(makeParagraph(""));
        root.append(makeParagraph("Third pargraph ends with anothr error."));
      } else if (name === "link_multi_paragraph") {
        root.append(makeParagraph("First pargraph has a tpyo. Second sentnce also needs fixing."));
        root.append(makeParagraph(""));
        const middle = $createParagraphNode();
        middle.append($createTextNode("Check the docs at "));
        const link = $createLinkNode("https://example.com/search?q=lexical+ax&lang=en&page=2");
        link.append($createTextNode("https://example.com/search?q=lexical+ax&lang=en&page=2"));
        middle.append(link);
        middle.append($createTextNode(" for mor details."));
        root.append(middle);
        root.append(makeParagraph(""));
        root.append(makeParagraph("Third pargraph ends with anothr error."));
      } else if (name === "pill") {
        const p = $createParagraphNode();
        p.append(new PillNode("t3-pstack:correct"));
        p.append($createTextNode(" Please fix teh typo in the composer."));
        root.append(p);
      } else {
        throw new Error(`Unknown scenario: ${name}`);
      }

      if (selectMode === "all") {
        $selectAll();
      } else {
        const last = root.getLastChild();
        if (last && $isElementNode(last)) {
          last.selectEnd();
        } else {
          root.selectEnd();
        }
      }
    },
    { discrete: true }
  );
  editorEl.focus();
  return getState();
}

function selectAll() {
  editorEl.focus();
  editor.update(
    () => {
      $selectAll();
    },
    { discrete: true }
  );
  return getState();
}

function setCaretEnd() {
  editorEl.focus();
  editor.update(
    () => {
      const root = $getRoot();
      const last = root.getLastChild();
      if (last && $isElementNode(last)) {
        last.selectEnd();
      } else {
        root.selectEnd();
      }
    },
    { discrete: true }
  );
  return getState();
}

function getState() {
  let result = null;
  editor.getEditorState().read(() => {
    const root = $getRoot();
    const links = [];
    const pills = [];
    collectStructure(root, links, pills);
    const paragraphs = root.getChildren().map((child) => child.getTextContent());
    result = {
      text: root.getTextContent(),
      dom_inner_text: editorEl.innerText,
      dom_text_content: editorEl.textContent,
      selection: computeSelectionOffsets(),
      paragraphs,
      links,
      pills,
      lexical_json: editor.getEditorState().toJSON(),
      paste_count: events.pasteCount,
      delete_count: events.deleteCount,
      last_paste: events.lastPaste,
      paste_history: events.pasteHistory.slice(),
      delete_events: events.deleteEvents.slice(),
      input_events: events.inputEvents.slice(-20),
    };
  });
  return result;
}

window.__lexicalFixture = {
  loadScenario,
  selectAll,
  setCaretEnd,
  focus: focusEnd,
  getState,
};

loadScenario("plain_multi_paragraph", "end");
