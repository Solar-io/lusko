// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R11 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.9, S13). The 17 language tables behind `LuskoClipCodeTokens`: comment forms, quotes, keywords and
// built-in types for each of the languages the page shows. Data, not logic, so adding a language is adding a row. Pure and Foundation-only, TEST-LINKED.

import Foundation

enum LuskoClipCodeLanguages {
    enum Mode { case code, markup, css, json, yaml, shell }

    struct Table: Sendable {
        var id: String
        var title: String
        var mode: Mode = .code
        var lineComments: [[UInt16]] = []
        var blockOpen: [UInt16] = []
        var blockClose: [UInt16] = []
        var quotes: Set<UInt16> = [0x22, 0x27]
        var triples: [[UInt16]] = []
        var ignoresCase = false
        /// A capitalised word that is not a keyword is a type (`String`, `Foo`).
        var capitalisedTypes = false
        var dashIdents = false
        /// `$name` and the like: left plain.
        var sigils: Set<UInt16> = []
        /// `@Override`, `#include`: the prefix and the word after it make one keyword.
        var prefix: UInt16?
        var keywords: Set<String> = []
        var types: Set<String> = []
    }

    private static func units(_ s: String) -> [UInt16] { Array(s.utf16) }
    private static func words(_ s: String) -> Set<String> { Set(s.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)) }

    private static let backtick: UInt16 = 0x60

    static let generic = Table(
        id: "generic", title: "Code", lineComments: [units("//"), units("#")], blockOpen: units("/*"), blockClose: units("*/"),
        quotes: [0x22, 0x27, backtick], capitalisedTypes: true,
        keywords: words("if else for while do switch case break continue return function func fn def class struct enum interface import from export package use using let var const val new this self true false null nil None try catch except finally throw throws raise async await public private protected static void int string bool"))

    static let all: [Table] = [
        Table(id: "swift", title: "Swift", lineComments: [units("//")], blockOpen: units("/*"), blockClose: units("*/"), triples: [units("\"\"\"")],
              capitalisedTypes: true, prefix: 0x40,
              keywords: words("""
              func let var if else guard return import struct class enum protocol extension switch case default for in while repeat break continue throw throws try catch defer do
              init deinit self super static final private public internal fileprivate open override mutating nonmutating lazy weak unowned where as is nil true false async await some any
              inout typealias associatedtype subscript get set willSet didSet operator precedencegroup rethrows indirect convenience required
              """),
              types: words("Int Double Float Bool String Character Array Dictionary Set Optional Any AnyObject Void Self Data Date URL UInt Int64 Int32 View Never")),
        Table(id: "python", title: "Python", lineComments: [units("#")], triples: [units("\"\"\""), units("'''")], capitalisedTypes: true, prefix: 0x40,
              keywords: words("""
              def class if elif else for while return import from as with try except finally raise pass break continue lambda yield global nonlocal assert del in is not and or
              None True False async await match case self
              """),
              types: words("int str float bool list dict set tuple bytes object type")),
        Table(id: "typescript", title: "TypeScript", lineComments: [units("//")], blockOpen: units("/*"), blockClose: units("*/"), quotes: [0x22, 0x27, backtick],
              capitalisedTypes: true, prefix: 0x40,
              keywords: words("""
              const let var function return if else for while do switch case break continue new this class extends implements interface type enum import export from default as
              async await try catch finally throw typeof instanceof in of void null undefined true false readonly public private protected static abstract declare namespace keyof
              satisfies yield delete super get set
              """),
              types: words("string number boolean any unknown never object symbol bigint Promise Array Record Partial Map Set")),
        Table(id: "go", title: "Go", lineComments: [units("//")], blockOpen: units("/*"), blockClose: units("*/"), quotes: [0x22, 0x27, backtick], capitalisedTypes: true,
              keywords: words("""
              package import func var const type struct interface map chan go defer return if else for range switch case default break continue fallthrough select goto nil true false
              """),
              types: words("int int8 int16 int32 int64 uint uint8 uint16 uint32 uint64 uintptr float32 float64 string bool byte rune error any complex128 complex64")),
        Table(id: "rust", title: "Rust", lineComments: [units("//")], blockOpen: units("/*"), blockClose: units("*/"), capitalisedTypes: true,
              keywords: words("""
              fn let mut const static struct enum impl trait pub use mod crate self super Self match if else for while loop in return break continue as ref move async await dyn where
              unsafe extern type true false box
              """),
              types: words("i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize f32 f64 bool char str String Vec Option Result Box Rc Arc")),
        Table(id: "java", title: "Java", lineComments: [units("//")], blockOpen: units("/*"), blockClose: units("*/"), triples: [units("\"\"\"")], capitalisedTypes: true, prefix: 0x40,
              keywords: words("""
              public private protected class interface enum extends implements static final abstract void new return if else for while do switch case default break continue try catch
              finally throw throws import package this super instanceof synchronized volatile transient native null true false var record sealed permits
              """),
              types: words("int long short byte char float double boolean String Object Integer Long Double List Map Set")),
        Table(id: "csharp", title: "C#", lineComments: [units("//")], blockOpen: units("/*"), blockClose: units("*/"), capitalisedTypes: true, prefix: 0x23,
              keywords: words("""
              using namespace class struct interface enum public private protected internal static readonly const virtual override abstract sealed new return if else for foreach while
              do switch case default break continue try catch finally throw async await var null true false this base in out ref is as get set value yield partial record
              """),
              types: words("int long short byte char float double decimal bool string object void List Dictionary Task")),
        Table(id: "cpp", title: "C++", lineComments: [units("//")], blockOpen: units("/*"), blockClose: units("*/"), capitalisedTypes: false, prefix: 0x23,
              keywords: words("""
              if else for while do switch case default break continue return class struct union enum namespace using template typename typedef public private protected virtual
              override final static const constexpr inline new delete this try catch throw nullptr true false auto operator friend explicit extern volatile mutable noexcept
              """),
              types: words("int long short char float double bool void unsigned signed size_t string vector map set unique_ptr shared_ptr cout cin endl std wchar_t")),
        Table(id: "ruby", title: "Ruby", lineComments: [units("#")], blockOpen: units("=begin"), blockClose: units("=end"), capitalisedTypes: true, sigils: [0x40, 0x24],
              keywords: words("""
              def end class module if elsif else unless case when while until for in do begin rescue ensure raise return yield self super nil true false and or not then require
              require_relative include extend attr_accessor attr_reader attr_writer puts print lambda proc loop break next redo retry alias defined
              """)),
        Table(id: "php", title: "PHP", lineComments: [units("//"), units("#")], blockOpen: units("/*"), blockClose: units("*/"), capitalisedTypes: true, sigils: [0x24],
              keywords: words("""
              php function class interface trait extends implements namespace use public private protected static final abstract const new return if elseif else for foreach while do
              switch case default break continue try catch finally throw echo print isset unset empty array null true false this self parent as fn match global
              """),
              types: words("int string float bool array object mixed void callable iterable")),
        Table(id: "kotlin", title: "Kotlin", lineComments: [units("//")], blockOpen: units("/*"), blockClose: units("*/"), triples: [units("\"\"\"")], capitalisedTypes: true, prefix: 0x40,
              keywords: words("""
              fun val var class object interface data sealed enum companion override open abstract final private public protected internal import package return if else when for while do
              break continue try catch finally throw is in as null true false this super init constructor by lateinit suspend inline typealias where out
              """),
              types: words("Int Long Short Byte Char Float Double Boolean String Any Unit Nothing List Map Set Array")),
        Table(id: "sql", title: "SQL", lineComments: [units("--")], blockOpen: units("/*"), blockClose: units("*/"), ignoresCase: true,
              keywords: words("""
              select from where and or not in is null like between join inner left right full outer cross on group by order having limit offset insert into values update set delete create
              table alter drop index view primary key foreign references unique default constraint as distinct union all exists case when then else end asc desc with begin commit rollback
              """),
              types: words("int integer bigint smallint serial varchar char text boolean bool date time timestamp datetime decimal numeric float double real uuid json jsonb blob")),
        Table(id: "bash", title: "Bash", mode: .shell, lineComments: [units("#")], sigils: [0x24],
              keywords: words("""
              if then else elif fi for while until do done case esac in function select time export local readonly return exit break continue source alias unset set shift declare
              """)),
        Table(id: "yaml", title: "YAML", mode: .yaml, lineComments: [units("#")], dashIdents: true,
              keywords: words("true false null yes no on off True False Null")),
        Table(id: "json", title: "JSON", mode: .json, quotes: [0x22], keywords: words("true false null")),
        Table(id: "css", title: "CSS", mode: .css, blockOpen: units("/*"), blockClose: units("*/"), dashIdents: true, prefix: 0x40,
              keywords: words("important inherit initial unset auto none")),
        Table(id: "html", title: "HTML", mode: .markup, blockOpen: units("<!--"), blockClose: units("-->")),
    ]

    private static let byID: [String: Table] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    /// Every language id the scanner knows, in the order the page lists them.
    static var ids: [String] { all.map(\.id) }

    static func title(of id: String) -> String { byID[id]?.title ?? generic.title }

    static func table(for id: String?) -> Table { id.flatMap { byID[$0] } ?? generic }
}
