#!/usr/bin/perl
#################################################################
#################################################################


use strict;


#################################################################
#################################################################
##
## class for ASN specifics
##
#################################################################
#################################################################

package App::IPSetMgr::Commands::BulkLoad;

$App::IPSetMgr::Commands::BulkLoad::VERSION = '1.0';

use App::IPSetMgr::Commands::base;
use base qw(App::IPSetMgr::Commands::base);

use App::IPSetMgr::Util::IP;

use IO::File;

use Data::Dumper;
$Data::Dumper::Indent = 1;
$Data::Dumper::Sortkeys = 1;

#################################################################
#################################################################

sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;

    my $self = $class->SUPER::new( shift || {},
                @_,

                '_set'   => undef,
            );

    return undef
        if ! $self->main;

    # And install command handler
    $self->main->add_command_handlers( $self,
        {
            'bulkload'  => 'bulkload',
        } );

    return $self;
}

#################################################################
#################################################################
##


sub die { my $self = shift; return $self->main->die(@_); }
sub format { my $self = shift; return $self->main->format(@_); }
sub source { my $self = shift; return $self->main->source(@_); }

sub _add_ip { my $self = shift; return $self->main->_add_ip(@_); }
sub db_warn { my $self = shift; return $self->main->db_warn(@_); }


#################################################################
#################################################################


#################################################################
#################################################################
##
##


sub
_bulkload_line
{
    my $self = shift;
    my $line = shift;

    my (@b,$ip,$l,$comment);

    @b = split /\s+/, $line;

    # ipset save
    return 0 if $b[0] eq 'create';

    # ipset save
    if ( $b[0] eq 'add' )
    {
        # queuename followed by IP
        # $b[2] = IP.
        shift @b;
        shift @b;
    }
    else
    {
        # assume ipt which is basically the same verb & queue 
    }

    if ( ! ( $l = App::IPSetMgr::Util::IP->new( $b[0] ) ) )
    {
        print STDERR "Ignoring <$b[0]> ". $App::IPSetMgr::Util::IP::Error. "\n";
        return;
    }
    shift @b;
    if ( $b[0] eq 'comment' )
    {
        # comment present, ought to cut from original line but pah!
        shift @b;
        $comment = join( ' ', @b );
    }
    else
    {
        $comment = '';
    }

    # Should now have everything
    return $self->_set->AddIPEntriesForQueue( $comment, $self->source || '', $l );
}

sub
_bulkload_from_fh
{
    my $self = shift;
    my $fh = shift;
    my $progress = shift;

    my($fname,$line,$cnt,$work,$rv,$pp,$pstr);

    $pstr = [
        "|\r",
        "/\r",
        "-\r",
        "\\\r",
        ];

    $work = $cnt = 0;
    $self->dbh->begin_work;
    while( defined( $line = $fh->getline ) )
    {
        chomp($line);

        # remove comments/empties
        next if substr($line,0,1) eq '#';
        next if ! length($line);

        $rv = $self->_bulkload_line( $line );
        $work += $rv;
        $cnt  += $rv;
        if ($work>1000) # ticks about right
        {
            $self->dbh->commit;
            $self->dbh->begin_work;
            $work = 0;
            if ($progress)
            {
                print STDERR $pstr->[$pp++];
                $pp &= 0x03;
            }
        }
    };
    $self->dbh->commit;
    return $cnt;
}

sub
_bulkload_named_file
{
    my $self = shift;
    my($fname,$fh,$cnt);

    foreach $fname( @_ )
    {
        $self->die( "File does not exist - $fname" )
            if ! -f $fname;

        $fh = IO::File->new( $fname, 'r' );

        $self->die( "Unable to open file $fname" )
            if ! $fh;

        print STDERR "Loading $fname\n";
        $cnt = $self->_bulkload_from_fh( $fh, $self->interactive );
        print STDERR "Loaded $cnt entries\n";

        $fh->close;
    }
}

sub
_bulkload_files
{
    my $self = shift;
    my($fname,$fh,$fmt,$line,$loaded);
    foreach $fname( @_ )
    {
        if ( $fname eq '-' )
        {
            # stdin load
            print STDERR "Loading from STDIN";
            my $cnt = $self->_bulkload_from_fh( \*STDIN, $self->interactive );
            print STDERR "Loaded $cnt entries\n";
        }
        else
        {
            $self->_bulkload_named_file( $fname );
        }
    }
}

sub
bulkload
{
    my $self = shift;

    $self->_set( $self->require_valid_setname );

    $self->die( "format must be ipset or ipt" )
        if $self->format ne 'ipset' && $self->format ne 'ipt';

    $self->_bulkload_files( $self->filename )
        if $self->filename;

    $self->_bulkload_files( @_ )
        if scalar(@_);

    return 0;
}


#################################################################
#################################################################
##
##


1;

#################################################################
#################################################################

__END__

=head1 NAME

B<App::IPSetMgr::Commands::BulkLoad> - Bulk load queue data

=head1 SYNOPSIS

This module handles loading of IP data.

=head2 bulkload

The bulkload routine loads a given file which contains lines
containing either plain IP/cidr or ipset save data.

=head1 VERSION

version 1.0


=cut

#################################################################
## vi: sw=4 et
#################################################################
