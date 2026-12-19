# The plain-language DSCSA guides under /guides: one entry per page, in
# the order the index lists them. Each page's body lives in
# app/views/guides/<slug>.html.erb; this registry holds what the index,
# the sitemap and the page head need.
#
# Every factual claim in the DSCSA guides was checked against FD&C Act
# sections 581-582 and FDA's 2026-08-06 small-dispenser exemption notice
# on REVIEWED_ON. Re-check them, and bump REVIEWED_ON, before changing
# any. Dates come from DscsaDeadline so nothing goes stale. A guide on
# another subject says what it was checked against in reviewed_against.
class Guide
  REVIEWED_ON = Date.new(2026, 11, 13)
  DSCSA_SOURCES = "FD&C Act sections 581–582 and FDA’s small-dispenser exemption notice".freeze

  # summary is the one-line teaser on the index; description is the
  # longer search-result / link-preview text (aim for 120-160 chars).
  # reviewed_on is when that guide's claims were last checked against the
  # statute (defaults to REVIEWED_ON, when the first six were checked).
  Entry = Data.define(:slug, :title, :summary, :description, :reviewed_on, :reviewed_against) do
    def initialize(slug:, title:, summary:, description:, reviewed_on: REVIEWED_ON, reviewed_against: DSCSA_SOURCES)
      super
    end

    def dscsa? = reviewed_against == DSCSA_SOURCES
  end

  ALL = [
    Entry.new(slug: "dscsa-compounding-pharmacies", title: "DSCSA for compounding pharmacies",
              summary: "What DSCSA covers when you compound, and what it doesn't.",
              description: "Compounded 503A and 503B drugs aren't DSCSA \"product\", but the commercial drugs you buy and stock are. What applies to compounding pharmacies today."),
    Entry.new(slug: "dscsa-long-term-care-pharmacies", title: "DSCSA for long-term care pharmacies",
              summary: "Facility deliveries, pharmacy-to-pharmacy sales, and the headcount question for multi-site groups.",
              description: "DSCSA for long-term care pharmacies: facility deliveries, pharmacy-to-pharmacy sales, and how multi-site groups count staff for the small-dispenser exemption."),
    Entry.new(slug: "dscsa-specialty-pharmacies", title: "DSCSA for specialty pharmacies",
              summary: "High-value, cold-chain product and the obligations that apply today.",
              description: "DSCSA for specialty pharmacies handling high-value and cold-chain product: authorized partners, transaction records, and suspect-product duties that apply now."),
    Entry.new(slug: "dscsa-pharmacy-delivery", title: "DSCSA and pharmacy delivery",
              summary: "Why delivery to a patient isn't a DSCSA transaction, and what delivery records are for.",
              description: "Delivering to a patient isn't a DSCSA transaction. What pharmacy delivery records are still for, and what a clean chain-of-custody record looks like."),
    Entry.new(slug: "dscsa-transaction-information-statement", title: "Transaction information, statements, and the end of transaction history",
              summary: "What \"T3\" means now, what you must keep, and for how long.",
              description: "Transaction history ended in 2023. What pharmacies must still receive and keep: transaction information and statements, held at least six years."),
    Entry.new(slug: "dscsa-suspect-illegitimate-product", title: "Handling suspect and illegitimate product",
              summary: "Quarantine, investigation, and the 24-hour notice, step by step.",
              description: "How a pharmacy handles suspect and illegitimate drug product under DSCSA: quarantine, investigation, and the 24-hour notice to FDA (Form 3911) and partners."),
    Entry.new(slug: "dscsa-small-dispenser-staff-count", title: "Counting staff for the small-dispenser exemption",
              summary: "Who counts, who doesn't, and how to write the number down -- including for multi-store owners.",
              description: "How to count full-time pharmacists and technicians for FDA's small-dispenser exemption, why multi-store owners count every store, and how to document it.",
              reviewed_on: Date.new(2026, 11, 24)),
    Entry.new(slug: "dscsa-authorized-trading-partners", title: "Checking that your suppliers are authorized",
              summary: "What \"authorized\" means for each kind of supplier, and where to check it.",
              description: "DSCSA lets pharmacies buy only from authorized trading partners. What that means for manufacturers, wholesalers and 3PLs, and how to check and file it.",
              reviewed_on: Date.new(2026, 11, 24)),
    Entry.new(slug: "dscsa-records-request-two-business-days", title: "Answering a records request in two business days",
              summary: "When an official can ask, what you must produce, and a drill to prove you can.",
              description: "In a recall or suspect-product investigation, a pharmacy has two business days to produce its DSCSA records. What triggers it, what to send, how to practice.",
              reviewed_on: Date.new(2026, 11, 24)),
    Entry.new(slug: "delivery-signature-logs-audits", title: "Delivery signature logs that hold up in an audit",
              summary: "What PBM and Medicare auditors look for when you deliver, and the gaps that get claims taken back.",
              description: "If an auditor can't match a delivered prescription to an acceptable signature log, the claim can be recouped. What a complete delivery record includes.",
              reviewed_on: Date.new(2026, 12, 18),
              reviewed_against: "CMS’s DMEPOS proof-of-delivery guidance and pharmacy audit firms’ published PBM guidance")
  ].freeze

  SLUGS = ALL.map(&:slug).freeze

  def self.find(slug) = ALL.find { |entry| entry.slug == slug }
end
