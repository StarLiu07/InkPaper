# InkPaper User Guide

Welcome to InkPaper! This guide will help you get started and make the most of all features.

---

## 📚 Quick Navigation

### Getting Started
- [Quick Start Guide](getting-started.md) - First steps with InkPaper
- [Installation](getting-started.md#-installation) - How to install on your device
- [First Note](getting-started.md#-creating-your-first-note) - Create your first note

### Core Features
- [Markdown Support](getting-started.md#-creating-your-first-note) - Writing with Markdown
- [Todo Lists](getting-started.md#-essential-features) - Task management
- [Voice Input](getting-started.md#-essential-features) - Speech-to-text
- [Image Management](getting-started.md#-essential-features) - Working with images
- [Tags & Organization](getting-started.md#-essential-features) - Organizing your notes

### Advanced Features
- [AI Assistant](getting-started.md#-customizing-inkpaper) - Smart writing help
- [Note References](getting-started.md#-essential-features) - Linking notes together
- [Smart Reminders](getting-started.md#-essential-features) - Never forget important items

### Backup & Import
- [Local Notes](getting-started.md#-first-launch) - Using without a server
- [Import from Memos](getting-started.md#-migrating-notes-from-memos-optional) - One-time migration of old notes
- [WebDAV Backup](../../README.md) - Back up to your own storage
- [Import & Export](../../README.md) - Backup your data

### Customization
- [Themes & Fonts](getting-started.md#-customizing-inkpaper) - Personalize your experience
- [Settings](getting-started.md#-customizing-inkpaper) - Configure InkPaper
- [Language](getting-started.md#-customizing-inkpaper) - Choose your language

### Help & Troubleshooting
- [FAQ](https://inkpaper.cn/pages/faq.html) - Frequently asked questions
- [Troubleshooting](getting-started.md#-having-issues) - Common issues and solutions
- [Contact Support](getting-started.md#-having-issues) - Get help

---

## 🎯 What is InkPaper?

InkPaper is a powerful yet simple note-taking app that helps you:

- 📝 **Capture Ideas Quickly** - Write notes with full Markdown support
- ✅ **Manage Tasks** - Interactive todo lists
- 🎤 **Voice Input** - Convert speech to text
- 💾 **Your Data Stays Yours** - Notes live on the device, with optional WebDAV backup
- 🤖 **AI-Powered** - Intelligent note enhancement
- 🔒 **Privacy First** - Your data, your control

---

## 🚀 Quick Start

### 1. Choose Your Mode

**Local Mode** (Default)
- Notes are stored on your device
- No account required
- Take notes offline. Memos import, optional automatic WebDAV backup, and other online features require a connection

**Coming from Memos?** (Optional)
- Open **Backup & Import → Import from Memos** to read old notes into the app once
- Attachments downloaded during the import work offline; ordinary external links still need a network connection
- It is an import, not a sync: nothing keeps talking to the old server

### 2. Create Your First Note

1. Tap the **+** button
2. Write your note using Markdown
3. Add tags with `#tagname`
4. Save automatically

### 3. Explore Features

- Try **voice input** 🎤
- Create **todo lists** ✅
- Upload **images** 📷
- Set **reminders** ⏰

---

## 🎓 Learning Path

### For Beginners
1. [Quick Start Guide](getting-started.md)
2. [Creating Your First Note](getting-started.md#-creating-your-first-note)
3. [Basic Markdown](getting-started.md#-creating-your-first-note)
4. [Using Tags](getting-started.md#-essential-features)

### For Intermediate Users
1. [Todo Lists](getting-started.md#-essential-features)
2. [Voice Input](getting-started.md#-essential-features)
3. [Note References](getting-started.md#-essential-features)
4. [Import from Memos](getting-started.md#-migrating-notes-from-memos-optional)

### For Advanced Users
2. [AI Assistant](../../README.md)
3. [Advanced Markdown](getting-started.md#-creating-your-first-note)
4. [Custom Themes](getting-started.md#-customizing-inkpaper)

---

## 📖 Feature Overview

### Writing & Editing

| Feature | Description | Guide |
|---------|-------------|-------|
| 📝 Markdown | Full Markdown syntax support | [Learn More](getting-started.md#-creating-your-first-note) |
| ✅ Todo Lists | Interactive task management | [Learn More](getting-started.md#-essential-features) |
| 🎤 Voice Input | Speech-to-text conversion | [Learn More](getting-started.md#-essential-features) |
| 📷 Images | Upload and manage images | [Learn More](getting-started.md#-essential-features) |

### Organization

| Feature | Description | Guide |
|---------|-------------|-------|
| 🏷️ Tags | Categorize with tags | [Learn More](getting-started.md#-essential-features) |
| 📌 Pin Notes | Keep important notes on top | [Learn More](getting-started.md#-essential-features) |
| 🔍 Search | Find notes quickly | [Learn More](getting-started.md#-essential-features) |
| 📁 Organize | Sort and filter notes | [Learn More](getting-started.md#-essential-features) |

### Advanced Features

| Feature | Description | Guide |
|---------|-------------|-------|
| 🤖 AI Assistant | Smart suggestions | [Learn More](../../README.md) |
| 📊 Heatmap | Track activity | [Learn More](../../README.md) |
| 🔗 References | Link notes together | [Learn More](getting-started.md#-essential-features) |

### Backup & Import

| Feature | Description | Guide |
|---------|-------------|-------|
| 💾 Local Notes | No server needed | [Learn More](getting-started.md#-first-launch) |
| 📥 Import from Memos | One-time migration of old notes | [Learn More](getting-started.md#-migrating-notes-from-memos-optional) |
| 📤 Export | Backup your data | [Learn More](../../README.md) |
| 🔄 WebDAV | Back up to your own storage | [Learn More](../../README.md) |

---

## 🎨 Interface Overview

### Main Screen

```
┌─────────────────────────────────┐
│  ☰  InkPaper          🔍  ⚙️     │  Header
├─────────────────────────────────┤
│                                 │
│  📝 My First Note      📌       │  Note Card
│  This is my note...             │
│  #tag1 #tag2                    │
│  2 hours ago                    │
│                                 │
│  📝 Another Note                │  Note Card
│  More content...                │
│                                 │
├─────────────────────────────────┤
│               ➕                 │  Add Button
└─────────────────────────────────┘
```

### Note Editor

```
┌─────────────────────────────────┐
│  ←  Save            🎤  📷  ⋮   │  Toolbar
├─────────────────────────────────┤
│                                 │
│  # Note Title                   │  Content Area
│                                 │
│  - [ ] Todo item 1              │
│  - [x] Completed item           │
│                                 │
│  Regular note content...        │
│                                 │
│  #tag1 #tag2                    │
│                                 │
└─────────────────────────────────┘
```

---

## 💡 Tips & Tricks

### Writing Tips
- Use `#tags` for quick organization
- Create templates with common structures
- Use voice input for quick capture
- Add images for visual context

### Organization Tips
- Pin important notes to top
- Use consistent tagging system
- Review notes regularly
- Create note references for related content

### Productivity Tips
- Set reminders for actionable items
- Use todo lists for task tracking
- Use AI assistant for brainstorming
- Export regularly for backup

### Advanced Tips
- Build a web of notes with references
- Use related notes and references to rediscover connections
- Customize fonts for comfortable reading
- Enable dark mode for night writing

---

## 🆘 Need Help?

### Common Questions
- [FAQ](https://inkpaper.cn/pages/faq.html) - Frequently asked questions
- [Troubleshooting](getting-started.md#-having-issues) - Fix common issues

### Get Support
- 📧 Email: [rsbgbn@126.com](mailto:rsbgbn@126.com)
- 💬 GitHub: [Discussions](https://github.com/liudengxing/InkPaper/discussions)
- 🐛 Report Bug: [Issues](https://github.com/liudengxing/InkPaper/issues)

### Community
- ⭐ Star on GitHub: [InkPaper Repository](https://github.com/liudengxing/InkPaper)
- 🌐 Website: [inkpaper.cn](https://inkpaper.cn)

---

## 📱 Supported Platforms

- **Android**: 6.0 (API 23) and above（唯一支持平台）
- **Languages**: Chinese, English

---

## 🔄 Stay Updated

- Check [Changelog](../../CHANGELOG.md) for latest updates and version history
- Read the [project README](../../README.md) for features and download links

---

<div align="center">

**Ready to start?** → [Quick Start Guide](getting-started.md)

[Back to Main README](../../README.md)

</div>

