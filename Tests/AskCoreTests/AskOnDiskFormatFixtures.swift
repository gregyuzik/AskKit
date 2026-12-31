import Foundation

/// The forms `AskOnDiskFormatTests` pins, as a build of AskKit wrote them.
///
/// JSON kept in Swift rather than in `.json` files beside the tests: a file a
/// target doesn't declare as a resource is one SwiftPM warns about. Change one
/// only with the form on disk, and only with a decoder that still reads what
/// it held before.
nonisolated enum AskOnDiskFormatFixtures {
    /// `ask-thread.json` holding three turns, and a filing under `threads/`
    /// holding the same: one answered, one failed, one handed to the app,
    /// each stamped with the reader that read it (`AskThreadEntry.replyReader`).
    ///
    /// As builds before turns were saved with their ids wrote it, which is how
    /// installs still hold it. A build since writes the same and each turn's
    /// `id` (`threadIDs`), so what it writes is this with those put in.
    static let thread = #"""
    [
      {
        "answer": {
          "basis": "Both came out in 1969.",
          "followUps": ["Which is on vinyl?"],
          "grounding": "tool call",
          "isTruncated": false,
          "matches": [
            {"displayTitle": "Abbey Road", "id": "abbey-road"},
            {"displayTitle": "Let It Be", "id": "let-it-be"}
          ],
          "payload": "eyJzaGVsZiI6Mn0=",
          "proposal": {
            "actionLabel": "Mark as lent",
            "detail": "To Sam, until Friday",
            "id": "6F9619FF-8B86-D011-B42D-00C04FC964FF",
            "kind": "perform",
            "payload": "eyJpZCI6ImFiYmV5LXJvYWQifQ==",
            "systemImage": "arrow.up.forward.circle",
            "title": "Mark Abbey Road as lent"
          },
          "questionKind": "which",
          "text": "Two: Abbey Road and Let It Be.",
          "tiles": [
            {"displayTitle": "Abbey Road", "id": "abbey-road"}
          ]
        },
        "answerSawPhoto": true,
        "askedAt": 783000000.25,
        "failureIsRetryable": false,
        "feedback": "positive",
        "photo": {"label": "A shelf of records", "reference": "photo-1"},
        "proposalOutcome": {"confirmed": {"_0": "Marked Abbey Road as lent."}},
        "question": "Which of my records are from 1969?",
        "replyReader": 1,
        "stopped": false,
        "summarizedBefore": true,
        "text": "Two: Abbey Road and Let It Be.",
        "tier": "privateCloud"
      },
      {
        "answerSawPhoto": false,
        "askedAt": 783000060.5,
        "failure": {"quotaReached": {"resetDate": 783086400}},
        "failureIsRetryable": true,
        "failureMessage": "You've reached today's limit.",
        "question": "And the oldest?",
        "replyReader": 1,
        "stopped": false,
        "summarizedBefore": false,
        "text": "The oldest is",
        "tier": "onDevice"
      },
      {
        "answer": {
          "followUps": [],
          "isTruncated": false,
          "matches": [
            {"displayTitle": "Let It Be", "id": "let-it-be"}
          ],
          "proposal": {
            "actionLabel": "Open",
            "id": "0E984725-C51C-4BF4-9960-E1C80E27ABA0",
            "kind": "handOff",
            "payload": "",
            "title": "Add a note to Let It Be"
          },
          "text": "Open it to add one.",
          "tiles": []
        },
        "answerSawPhoto": false,
        "askedAt": 783000120,
        "failureIsRetryable": false,
        "feedback": "negative",
        "proposalOutcome": {"handedOff": {"_0": "Opened in the app."}},
        "question": "Can I add a note to Let It Be?",
        "replyReader": 1,
        "stopped": false,
        "summarizedBefore": false,
        "text": "Open it to add one.",
        "tier": "privateCloud"
      }
    ]
    """#

    /// The ids `thread`'s turns have as this build writes them: ids of their
    /// own, as a turn asked in it has.
    static let threadIDs = [
        "4C1D0F0E-6B0B-4F5E-9C37-2B8A5D1E7F60", "A7E3B9C2-51D4-4E8F-8B26-0C9D3F7A1E54", "0F8D6C3A-92B7-4A1C-A5E0-7D4B2F9E6C18"
    ]

    /// The ids they have where the file holds none (`AskTurnID`), worked out
    /// apart from AskKit's code. A copy one build read is joined with a copy
    /// another reads, so these never change.
    static let threadDerivedIDs = [
        "1B24D0A5-FFF0-8CB2-8AA3-8B0890277A6A", "99EFF5CC-A944-8DF2-9CD1-952B9D9B5128", "69D69BCA-A714-8704-98C0-A59F649DEB5E"
    ]

    /// And the ids of `olderThread`'s turns, which have no date: their words
    /// give them.
    static let olderThreadDerivedIDs = ["CECBA895-16DE-84C8-927C-4C220FCF1D4A", "7CC6D078-57C4-8BCD-A48C-90FB7E365860"]

    /// And of `proposalInFlight`'s one turn.
    static let proposalInFlightDerivedIDs = ["2BDFBE38-E6D1-8C31-88E0-D36CCA0BA9F9"]

    /// The JSON objects of `fixture`, a thread's turns, with `ids` put in where
    /// given, one a turn: what a build that saves turns with their ids writes
    /// where an earlier one wrote `fixture`.
    static func turns(of fixture: String, ids: [Any] = []) throws -> [[String: Any]] {
        var turns = try JSONSerialization.jsonObject(with: Data(fixture.utf8)) as? [[String: Any]] ?? []
        for (index, id) in ids.enumerated() { turns[index]["id"] = id }
        return turns
    }

    /// `threads/index.json`: the chats filed, newest first, and those whose
    /// deletion hasn't taken yet. A build that saves turns with their ids
    /// writes a filing's first and last beside these keys (`firstTurn`,
    /// `lastTurn`), and none for a summary that has none, as here.
    static let index = #"""
    {
      "deleted": ["F1E2D3C4-B5A6-4978-8695-A4B3C2D1E0F9"],
      "threads": [
        {
          "id": "8D7C6B5A-4E3F-4A1B-9C2D-0E1F2A3B4C5D",
          "startedAt": 783000000.25,
          "title": "Which of my records are from 1969?",
          "turnCount": 3,
          "updatedAt": 783000120
        },
        {
          "id": "1A2B3C4D-5E6F-4A8B-9C0D-1E2F3A4B5C6D",
          "title": "What do I own?",
          "turnCount": 1,
          "updatedAt": 782000000
        }
      ]
    }
    """#

    /// Every `AskError`, as a turn's `failure` holds it.
    static let failures = #"""
    [
      {"modelUnavailable": {"_0": "offline"}},
      {"couldNotAnswer": {}},
      {"couldNotReadData": {}},
      {"ungrounded": {}},
      {"refused": {}},
      {"privateCloudUnreachable": {}},
      {"contextTooLarge": {}},
      {"photosNotSupported": {}},
      {"requestNotSupported": {}},
      {"quotaReached": {"resetDate": 783086400}},
      {"quotaReached": {}},
      {"model": {"tag": "offline"}},
      {"stopped": {}}
    ]
    """#

    /// A thread an earlier build wrote, with none of the fields added since:
    /// read only, as installs still hold it.
    static let olderThread = #"""
    [
      {
        "answer": {
          "matches": [{"displayTitle": "Rumours", "id": "rumours"}],
          "proposal": {
            "actionLabel": "Mark as lent",
            "id": "3B2A1C0D-9E8F-4A7B-8C6D-5E4F3A2B1C0D",
            "title": "Mark Rumours as lent"
          },
          "text": "Rumours and Abbey Road."
        },
        "question": "Which records do I own?",
        "text": "Rumours and Abbey Road.",
        "tier": "onDevice"
      },
      {
        "failureMessage": "Couldn't answer that.",
        "question": "And the oldest?"
      }
    ]
    """#

    /// `threads/index.json` as an earlier build wrote it, with no deletions
    /// and summaries without a first turn's date or a count of turns: read
    /// only, as installs still hold it.
    static let olderIndex = #"""
    {
      "threads": [
        {"id": "1A2B3C4D-5E6F-4A8B-9C0D-1E2F3A4B5C6D", "title": "What do I own?", "updatedAt": 782000000}
      ]
    }
    """#

    /// Every `AskUnavailability`, as a turn's `failure` holds it.
    static let unavailable = #"""
    [
      {"modelUnavailable": {"_0": "appleIntelligenceOff"}},
      {"modelUnavailable": {"_0": "deviceNotEligible"}},
      {"modelUnavailable": {"_0": "modelNotReady"}},
      {"modelUnavailable": {"_0": "systemNotReady"}},
      {"modelUnavailable": {"_0": "languageNotSupported"}},
      {"modelUnavailable": {"_0": "notEntitled"}},
      {"modelUnavailable": {"_0": "offline"}},
      {"modelUnavailable": {"_0": "unknown"}}
    ]
    """#

    /// Every `AskProposalOutcome`, as a turn's `proposalOutcome` holds it.
    static let outcomes = #"""
    [
      {"confirmed": {"_0": "Marked Abbey Road as lent."}},
      {"confirmed": {}},
      {"handedOff": {"_0": "Opened in the app."}},
      {"handedOff": {}},
      {"cancelled": {}},
      {"declined": {}},
      {"failed": {"_0": "The library couldn't be reached."}},
      {"failed": {}},
      {"performing": {}},
      {"undoing": {}},
      {"undone": {"_0": "Abbey Road is back on the shelf."}},
      {"undone": {}}
    ]
    """#

    /// Every form of a turn's `proposalUndo`: a change that can be undone, an
    /// undo that is out, one carried out, one the app refused with a line and
    /// without, and one whose value is in a file, done and out.
    static let undos = #"""
    [
      {"value": "eyJ3YXMiOiJvZmZpY2UifQ==", "asked": 0},
      {"value": "eyJ3YXMiOiJvZmZpY2UifQ==", "asked": 1, "line": "Marked Abbey Road as lent."},
      {"asked": 1},
      {"value": "eyJ3YXMiOiJvZmZpY2UifQ==", "asked": 1, "refusal": {"line": "Abbey Road was moved since."}},
      {"value": "eyJ3YXMiOiJvZmZpY2UifQ==", "asked": 1, "refusal": {}},
      {"kept": "6F9619FF-8B86-D011-B42D-00C04FC964FF", "asked": 0},
      {"kept": "6F9619FF-8B86-D011-B42D-00C04FC964FF", "asked": 1, "line": "Marked Abbey Road as lent."}
    ]
    """#

    /// A turn whose proposal the reader confirmed and whose perform hadn't
    /// returned when it was written: an answer, its card, and the outcome a
    /// build before `performing` existed has no case for.
    static let proposalInFlight = #"""
    [
      {
        "question": "Can I lend Abbey Road to Sam?",
        "replyReader": 1,
        "text": "Abbey Road is on your shelf.",
        "answer": {
          "text": "Abbey Road is on your shelf.",
          "matches": [],
          "tiles": [],
          "followUps": [],
          "isTruncated": false,
          "proposal": {
            "id": "6F9619FF-8B86-D011-B42D-00C04FC964FF",
            "kind": "perform",
            "title": "Mark Abbey Road as lent",
            "actionLabel": "Mark as lent",
            "payload": ""
          }
        },
        "failureIsRetryable": false,
        "stopped": false,
        "tier": "privateCloud",
        "askedAt": 783000300.5,
        "summarizedBefore": false,
        "proposalOutcome": {"performing": {}},
        "answerSawPhoto": false
      }
    ]
    """#

    /// Three turns as builds before the residue cut wrote them: a model's
    /// answer with a follow-up the reply's structure ran into, as the
    /// on-device model wrote one; a model's answer whose follow-ups the
    /// engine's clean left holding text that reads as Markdown, as a code
    /// span, an escape or an entity it took apart leaves; and a domain's own
    /// answer, with no tier, whose follow-up keeps what the domain gave it.
    static let followUpsAsSaved = #"""
    [
      {
        "answer": {
          "followUps": ["「どの本が一番古いですか？」]}<ctrl46>}", "Which is on vinyl?"],
          "matches": [{"displayTitle": "Abbey Road", "id": "abbey-road"}],
          "text": "Abbey Road."
        },
        "question": "Which of my records are from 1969?",
        "text": "Abbey Road.",
        "tier": "onDevice"
      },
      {
        "answer": {
          "followUps": ["Which *rare* ones are R&amp;B?", "1. Which came out first?"],
          "text": "Two of them."
        },
        "question": "How many of my records are rare?",
        "text": "Two of them.",
        "tier": "privateCloud"
      },
      {
        "answer": {
          "followUps": ["Show all records]}"],
          "text": "You own 12 records."
        },
        "question": "How many records do I own?",
        "text": "You own 12 records."
      }
    ]
    """#

    /// Nine turns as builds before the prose's residue cut (#150) wrote them,
    /// each holding what the reply's structure left after the prose, as the
    /// on-device model wrote it: five truncated answers, the last of them one
    /// the reader stopped, with the tail in the turn's `text` and the answer's
    /// alike; a turn that failed under prose it had drawn; a truncated answer
    /// that is all structure; a finished answer, tidied as it was kept, with
    /// the next key on a line of its own; and a domain's own truncated answer,
    /// with no tier.
    static let truncatedAsSaved = #"""
    [
      {
        "answer": {"isTruncated": true, "text": "どの本が最も人気があるか知りたいですか？」}ctrl46```jsonctrl46{"},
        "question": "Which book is the most popular?",
        "text": "どの本が最も人気があるか知りたいですか？」}ctrl46```jsonctrl46{",
        "tier": "onDevice"
      },
      {
        "answer": {"isTruncated": true, "text": "どの**本**が最も人気があるか知りたいですか？」, "},
        "question": "Which book is the most popular?",
        "text": "どの**本**が最も人気があるか知りたいですか？」, ",
        "tier": "onDevice"
      },
      {
        "answer": {"isTruncated": true, "text": "これらは特定の用途に使われる可能性があります。\n\nquestionKind: "},
        "question": "What are these tools for?",
        "text": "これらは特定の用途に使われる可能性があります。\n\nquestionKind: ",
        "tier": "onDevice"
      },
      {
        "answer": {"isTruncated": true, "text": "これらの道具は彼が所有するもののひとつです。,"},
        "question": "Whose tools are these?",
        "text": "これらの道具は彼が所有するもののひとつです。,",
        "tier": "onDevice"
      },
      {
        "answer": {"isTruncated": true, "text": "次の質問は、「どれが古い？」と、「どれが新しい？」です。」}<ctrl46>```json{<ctrl46>type:object"},
        "question": "What should I ask next?",
        "stopped": true,
        "text": "次の質問は、「どれが古い？」と、「どれが新しい？」です。」}<ctrl46>```json{<ctrl46>type:object",
        "tier": "onDevice"
      },
      {
        "failure": {"contextTooLarge": {}},
        "failureMessage": "That's too much to answer at once.",
        "question": "And the rest?",
        "text": "これです。}ctrl46",
        "tier": "onDevice"
      },
      {
        "answer": {"isTruncated": true, "text": "」}<ctrl46>"},
        "question": "Which is it?",
        "text": "」}<ctrl46>",
        "tier": "onDevice"
      },
      {
        "answer": {"text": "これらは特定の用途に使われる可能性があります。\n\nquestionKind:"},
        "question": "What are these tools for?",
        "text": "これらは特定の用途に使われる可能性があります。\n\nquestionKind:",
        "tier": "onDevice"
      },
      {
        "answer": {"isTruncated": true, "text": "これです。」}ctrl46"},
        "question": "Which is it?",
        "text": "これです。」}ctrl46"
      }
    ]
    """#

    /// Three turns of a model's, as builds before the stamp saved them, each
    /// an answer with no prose before the reply's structure: a truncated
    /// answer the reader stopped, a finished one, and a truncated one that
    /// carries a proposal the reader confirmed.
    static let allStructureAsSaved = #"""
    [
      {
        "answer": {"isTruncated": true, "text": "」}<ctrl46>"},
        "question": "Which is it?",
        "stopped": true,
        "text": "」}<ctrl46>",
        "tier": "onDevice"
      },
      {
        "answer": {"text": "questionKind: other"},
        "question": "What is it?",
        "text": "questionKind: other",
        "tier": "onDevice"
      },
      {
        "answer": {
          "isTruncated": true,
          "proposal": {
            "actionLabel": "Mark as lent",
            "id": "6F9619FF-8B86-D011-B42D-00C04FC964FF",
            "kind": "perform",
            "payload": "",
            "title": "Mark Abbey Road as lent"
          },
          "text": "」}<ctrl46>"
        },
        "proposalOutcome": {"confirmed": {"_0": "Marked Abbey Road as lent."}},
        "question": "Can I lend Abbey Road to Sam?",
        "text": "」}<ctrl46>",
        "tier": "onDevice"
      }
    ]
    """#

    /// Four turns stamped with the reader that read them, each holding what
    /// reads as the reply's structure: a finished answer with a key on a line
    /// of its own and a chip the reply's structure ran into, a truncated
    /// answer that is all structure, a turn that failed under prose with a
    /// token after it, and a finished answer a newer build's reader stamped.
    /// A reader stamped them, so they are as it left them.
    static let stampedAsSaved = #"""
    [
      {
        "answer": {
          "followUps": ["「どの本が一番古いですか？」]}<ctrl46>}"],
          "text": "これらは特定の用途に使われる可能性があります。\n\nquestionKind:"
        },
        "question": "What are these tools for?",
        "replyReader": 1,
        "text": "これらは特定の用途に使われる可能性があります。\n\nquestionKind:",
        "tier": "onDevice"
      },
      {
        "answer": {"isTruncated": true, "text": "」}<ctrl46>"},
        "question": "Which is it?",
        "replyReader": 1,
        "text": "」}<ctrl46>",
        "tier": "onDevice"
      },
      {
        "failure": {"contextTooLarge": {}},
        "failureMessage": "That's too much to answer at once.",
        "question": "And the rest?",
        "replyReader": 1,
        "text": "これです。}ctrl46",
        "tier": "onDevice"
      },
      {
        "answer": {"text": "これです。」}ctrl46"},
        "question": "Which is it?",
        "replyReader": 2,
        "text": "これです。」}ctrl46",
        "tier": "onDevice"
      }
    ]
    """#

    /// The actions a request was offered as, as an answer's `choices` holds them.
    static let choices = #"""
    [
        {"title": "Mark as Lent: Dune", "systemImage": "person", "action": "lend", "thing": "Dune", "isFirstOfSeveral": false},
        {"title": "Sort by Author", "systemImage": "arrow.up.arrow.down", "action": "sort", "thing": "", "isFirstOfSeveral": true}
    ]
    """#

    /// Every `AskGrounding`, as an answer's `grounding` holds it.
    static let groundings = #"""
    ["tool call", "app retrieved", "follow-up", "none"]
    """#
}
