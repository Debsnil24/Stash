import Foundation
import SwiftData

/// Schema versioning is on from v1, so the first schema change is an ordinary
/// migration rather than a rewrite.
public enum StashSchemaV1: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    public static var models: [any PersistentModel.Type] { [ClipboardItem.self] }
}

public enum StashMigrationPlan: SchemaMigrationPlan {
    public static var schemas: [any VersionedSchema.Type] { [StashSchemaV1.self] }
    public static var stages: [MigrationStage] { [] }
}
