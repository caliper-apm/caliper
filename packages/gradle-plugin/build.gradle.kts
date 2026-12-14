plugins {
    kotlin("jvm") version "2.1.20"
    `java-gradle-plugin`
    `maven-publish`
    signing
}

group = "io.github.caliper-apm"
version = providers.gradleProperty("caliperVersion").orElse("1.12.1").get()

java {
    withSourcesJar()
    withJavadocJar()
}

kotlin {
    jvmToolchain(21)
}

gradlePlugin {
    website.set("https://github.com/caliper-apm/caliper")
    vcsUrl.set("https://github.com/caliper-apm/caliper.git")
    plugins {
        create("caliperSymbols") {
            id = "io.github.caliper-apm.symbols"
            displayName = "Caliper APM Symbols & Release Registration Plugin"
            description = "Automatically registers Android releases and uploads R8/Hermes/Flutter symbol maps to Caliper APM."
            implementationClass = "io.caliper.apm.gradle.CaliperSymbolsPlugin"
        }
        create("caliperAutoInstrument") {
            id = "io.github.caliper-apm.autoinstrument"
            displayName = "Caliper APM Zero-Boilerplate ASM Auto-Instrumentation Plugin"
            description = "Compile-time allowlisted ASM bytecode weaving for OkHttp, @CaliperTrace, and Activity lifecycle TTID."
            implementationClass = "io.caliper.apm.gradle.CaliperAutoInstrumentPlugin"
        }
    }
}

dependencies {
    implementation("org.ow2.asm:asm:9.7.1")
    implementation("org.ow2.asm:asm-commons:9.7.1")
    compileOnly("com.android.tools.build:gradle-api:8.7.3")
    testImplementation("junit:junit:4.13.2")
    testImplementation("com.squareup.okhttp3:okhttp:4.12.0")
}

publishing {
    publications.withType<MavenPublication>().configureEach {
        pom {
            name.set("Caliper APM Gradle Plugins")
            description.set("Gradle ASM9 auto-instrumentation and R8/Flutter/Hermes symbol upload plugins for Caliper APM.")
            url.set("https://github.com/caliper-apm/caliper")
            licenses {
                license {
                    name.set("The Apache License, Version 2.0")
                    url.set("https://www.apache.org/licenses/LICENSE-2.0.txt")
                }
            }
            developers {
                developer {
                    id.set("caliper-apm")
                    name.set("Caliper APM Maintainers")
                    url.set("https://github.com/caliper-apm/caliper")
                }
            }
            scm {
                connection.set("scm:git:git://github.com/caliper-apm/caliper.git")
                developerConnection.set("scm:git:ssh://github.com/caliper-apm/caliper.git")
                url.set("https://github.com/caliper-apm/caliper")
            }
        }
    }
    repositories {
        val stagingDir = providers.gradleProperty("caliperMavenStagingDir").orNull
        if (!stagingDir.isNullOrBlank()) {
            maven {
                name = "StagingDir"
                url = uri(file(stagingDir))
            }
        }
    }
}

signing {
    val signingKey = providers.environmentVariable("CALIPER_SIGNING_KEY").orNull
    val signingPassword = providers.environmentVariable("CALIPER_SIGNING_PASSWORD").orNull
    isRequired = !signingKey.isNullOrBlank()
    if (!signingKey.isNullOrBlank()) {
        useInMemoryPgpKeys(signingKey, signingPassword ?: "")
        sign(publishing.publications)
    }
}
